import Foundation
import H10Analysis

/// Snapshot of real-time analysis results emitted at <= 10 Hz from `AnalysisPipeline` to `AppEngine`.
struct AnalysisSnapshot: Sendable {
    let heartRate: Int?
    let hrv: HRVMetrics?
    let signalQuality: SignalQuality
    let respirationRate: Double?
    let cadenceSPM: Double?
    let verticalOscillationCm: Double?
    let balanceLeftPercent: Double?
    let ongoingConditions: Set<RhythmEventType>
    let newBeats: [Beat]
    let newRR: [RRInterval]
    let newEvents: [RhythmEvent]
    let drainedEpochs: [EpochSummary]
    let drainedNightRawRR: [RawSleepRR]
}

/// Owns the single `RealtimeAnalyzer` and serial `DispatchQueue`, keeping all DSP work
/// and mutable queue-confined state cleanly outside `@MainActor`.
final class AnalysisPipeline {
    private let queue = DispatchQueue(label: "de.jebel.h10sleep.analysis", qos: .userInitiated)
    private let ecgBuffer = ECGRingBuffer(capacity: 4500) // ~34 s at 130 Hz
    private let analyzer: RealtimeAnalyzer
    private let onSnapshot: (AnalysisSnapshot) -> Void

    // Accessed exclusively on `queue`
    private var lastDataTimestamp: Timestamp?
    private var lastECGArrivalTime: TimeInterval = 0
    private var lastCleanECGBeatUptime: TimeInterval = 0
    private var lastHRArrivalUptime: TimeInterval = 0
    private var lastHRContact: Bool = false
    private var fallbackHR: Int?
    private var pendingBeats: [Beat] = []
    private var pendingRR: [RRInterval] = []
    private var pendingEvents: [RhythmEvent] = []
    private var pendingEpochs: [EpochSummary] = []
    private var pendingNightRawRR: [RawSleepRR] = []
    private var lastNightRawRRTimestamp: Timestamp?
    private var lastUIEmitTime: TimeInterval = 0
    private var isNightActive: Bool = false

    init(config: AnalyzerConfig, onSnapshot: @escaping (AnalysisSnapshot) -> Void) {
        self.analyzer = RealtimeAnalyzer(config: config)
        self.onSnapshot = onSnapshot
    }

    // MARK: - Thread-safe ECG Window

    func ecgWindow(seconds: Double) -> [ECGSample] {
        ecgBuffer.window(seconds: seconds)
    }

    func clearECGBuffer() {
        ecgBuffer.clear()
    }

    func clearLiveBuffers() {
        ecgBuffer.clear()
        queue.async { [weak self] in
            guard let self = self else { return }
            if self.isNightActive {
                let completed = self.analyzer.drainEpochs()
                if !completed.isEmpty {
                    self.pendingEpochs.append(contentsOf: completed)
                }
            }
            self.analyzer.reset()
            self.fallbackHR = nil
            self.lastHRContact = false
            self.lastHRArrivalUptime = 0
            self.lastCleanECGBeatUptime = 0
            self.lastECGArrivalTime = 0
            self.lastDataTimestamp = nil
            self.pendingBeats.removeAll(keepingCapacity: true)
            self.pendingRR.removeAll(keepingCapacity: true)
            self.pendingEvents.removeAll(keepingCapacity: true)
        }
    }

    // MARK: - Configuration & Night Control

    func updateConfig(_ config: AnalyzerConfig) {
        queue.async { [weak self] in
            self?.analyzer.config = config
        }
    }

    func setActivityActive(_ active: Bool) {
        queue.async { [weak self] in
            self?.analyzer.isActivityActive = active
        }
    }

    func startNight(discardPriorEpochs: Bool) {
        queue.async { [weak self] in
            guard let self = self else { return }
            if discardPriorEpochs {
                _ = self.analyzer.drainEpochs()
                self.pendingEpochs.removeAll(keepingCapacity: true)
                self.pendingNightRawRR.removeAll(keepingCapacity: true)
                self.lastNightRawRRTimestamp = nil
            }
            self.isNightActive = true
        }
    }

    func flushAndStopNight() async -> (epochs: [EpochSummary], rawRR: [RawSleepRR]) {
        await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self = self else {
                    continuation.resume(returning: ([], []))
                    return
                }
                self.isNightActive = false
                var flushed = self.pendingEpochs
                self.pendingEpochs.removeAll(keepingCapacity: true)
                flushed.append(contentsOf: self.analyzer.drainEpochs())
                let rawRR = self.pendingNightRawRR
                self.pendingNightRawRR.removeAll(keepingCapacity: true)
                self.lastNightRawRRTimestamp = nil
                continuation.resume(returning: (flushed, rawRR))
            }
        }
    }

    // MARK: - Sensor Ingestion

    func enqueueECG(_ samples: [ECGSample]) {
        guard !samples.isEmpty else { return }
        ecgBuffer.append(samples)

        queue.async { [weak self] in
            guard let self = self else { return }
            guard self.checkForGapAndResetIfNeeded(firstTimestamp: samples[0].t) else { return }
            self.lastDataTimestamp = samples[samples.count - 1].t
            self.lastECGArrivalTime = ProcessInfo.processInfo.systemUptime

            let output = self.analyzer.process(ecg: samples)
            self.collectAnalyzerOutput(output, deriveRRFromBeats: true)
            self.emitSnapshotIfNeeded(force: !output.events.isEmpty)
        }
    }

    func enqueueACC(_ samples: [ACCSample]) {
        guard !samples.isEmpty else { return }
        queue.async { [weak self] in
            guard let self = self else { return }
            self.analyzer.process(acc: samples)
            self.emitSnapshotIfNeeded(force: false)
        }
    }

    func enqueueHR(hr: Int, rrIntervals: [RRInterval], contact: Bool) {
        queue.async { [weak self] in
            guard let self = self else { return }
            let nowUptime = ProcessInfo.processInfo.systemUptime
            self.lastHRContact = contact
            if contact && hr > 0 {
                self.fallbackHR = hr
                self.lastHRArrivalUptime = nowUptime
            } else if !contact {
                self.fallbackHR = nil
            }

            let ecgIsFlowing = (nowUptime - self.lastECGArrivalTime) < 3.0
            let ecgBeatsStale = (nowUptime - self.lastCleanECGBeatUptime) >= 4.0

            if (!ecgIsFlowing || ecgBeatsStale) && !rrIntervals.isEmpty && contact {
                if !ecgIsFlowing {
                    guard self.checkForGapAndResetIfNeeded(firstTimestamp: rrIntervals[0].t) else { return }
                    self.lastDataTimestamp = rrIntervals[rrIntervals.count - 1].t
                    let output = self.analyzer.process(rr: rrIntervals)
                    self.collectAnalyzerOutput(output, deriveRRFromBeats: false)
                    // Append RR & night rawRR BEFORE emitting snapshot so 1-Hz mode never delays/drops them
                    self.pendingRR.append(contentsOf: rrIntervals)
                    if self.isNightActive {
                        for rr in rrIntervals where rr.ms.isFinite && rr.ms > 0 {
                            self.appendNightRawRRIfUnique(t: rr.t, ms: rr.ms)
                        }
                    }
                    self.emitSnapshotIfNeeded(force: !output.events.isEmpty)
                } else {
                    // ECG is flowing but noisy (no clean R-peaks for >= 4 s): keep HRV/DFA-alpha1 fed with H10 RR
                    self.pendingRR.append(contentsOf: rrIntervals)
                    if self.isNightActive {
                        for rr in rrIntervals where rr.ms.isFinite && rr.ms > 0 {
                            self.appendNightRawRRIfUnique(t: rr.t, ms: rr.ms)
                        }
                    }
                    self.emitSnapshotIfNeeded(force: false)
                }
            } else {
                self.emitSnapshotIfNeeded(force: !contact)
            }
        }
    }

    // MARK: - Private Helpers (queue-only)

    /// Returns `true` if the packet timestamp is acceptable, `false` to discard small negative deltas (`-5 < gap < 0`).
    private func checkForGapAndResetIfNeeded(firstTimestamp: Timestamp) -> Bool {
        if let prev = lastDataTimestamp {
            let gap = firstTimestamp - prev
            if gap > -5.0 && gap < 0.0 {
                return false
            }
            if gap > 5.0 || gap <= -5.0 {
                if gap <= -5.0 {
                    ecgBuffer.clear()
                }
                // Drain any completed epochs before resetting so overnight BLE reconnects never drop epochs
                let completed = analyzer.drainEpochs()
                if !completed.isEmpty && isNightActive {
                    pendingEpochs.append(contentsOf: completed)
                }
                analyzer.reset()
            }
        }
        return true
    }

    private func appendNightRawRRIfUnique(t: Timestamp, ms: Double) {
        if let lastT = lastNightRawRRTimestamp, abs(t - lastT) < 0.005 {
            return
        }
        lastNightRawRRTimestamp = t
        pendingNightRawRR.append(RawSleepRR(t: t, ms: ms, source: .stream))
    }

    private func collectAnalyzerOutput(_ output: AnalyzerOutput, deriveRRFromBeats: Bool) {
        if !output.beats.isEmpty {
            pendingBeats.append(contentsOf: output.beats)
            if deriveRRFromBeats {
                let nowUptime = ProcessInfo.processInfo.systemUptime
                for beat in output.beats {
                    if let rrMs = beat.rrMs, rrMs.isFinite, rrMs > 0 {
                        if beat.cls != .artifact {
                            pendingRR.append(RRInterval(t: beat.t, ms: rrMs))
                            lastCleanECGBeatUptime = nowUptime
                        }
                        if isNightActive {
                            appendNightRawRRIfUnique(t: beat.t, ms: rrMs)
                        }
                    }
                }
            }
        }
        if !output.events.isEmpty {
            pendingEvents.append(contentsOf: output.events)
        }
        let epochs = analyzer.drainEpochs()
        if !epochs.isEmpty && isNightActive {
            pendingEpochs.append(contentsOf: epochs)
        }
    }

    private func emitSnapshotIfNeeded(force: Bool) {
        let nowUptime = ProcessInfo.processInfo.systemUptime
        guard force || (nowUptime - lastUIEmitTime) >= 0.1 else { return }
        lastUIEmitTime = nowUptime

        let ecgIsFlowing = (nowUptime - lastECGArrivalTime) < 3.0
        let hrPacketFresh = lastHRContact && (nowUptime - lastHRArrivalUptime) < 8.0
        let freshFallback = hrPacketFresh ? fallbackHR : nil

        let hrValue: Int?
        let resolvedQuality: SignalQuality
        if ecgIsFlowing {
            resolvedQuality = analyzer.signalQuality
            if let analyzerHR = analyzer.currentHeartRate, analyzerHR.isFinite, analyzerHR > 0 {
                hrValue = Int(analyzerHR.rounded())
            } else {
                hrValue = freshFallback
            }
        } else {
            // In 1 Hz power-saving mode, ECG is intentionally off: derive contact & staleness from HR stream.
            resolvedQuality = hrPacketFresh ? .good : .noContact
            if hrPacketFresh {
                if let analyzerHR = analyzer.currentHeartRate, analyzerHR.isFinite, analyzerHR > 0 {
                    hrValue = Int(analyzerHR.rounded())
                } else {
                    hrValue = freshFallback
                }
            } else {
                hrValue = nil
            }
        }

        let snapshot = AnalysisSnapshot(
            heartRate: hrValue,
            hrv: analyzer.currentHRV,
            signalQuality: resolvedQuality,
            respirationRate: analyzer.currentRespirationRate,
            cadenceSPM: analyzer.currentCadenceSPM,
            verticalOscillationCm: analyzer.currentVerticalOscillationCm,
            balanceLeftPercent: analyzer.currentBalanceLeftPercent,
            ongoingConditions: analyzer.ongoingConditions,
            newBeats: pendingBeats,
            newRR: pendingRR,
            newEvents: pendingEvents,
            drainedEpochs: pendingEpochs,
            drainedNightRawRR: pendingNightRawRR
        )

        pendingBeats.removeAll(keepingCapacity: true)
        pendingRR.removeAll(keepingCapacity: true)
        pendingEvents.removeAll(keepingCapacity: true)
        pendingEpochs.removeAll(keepingCapacity: true)
        pendingNightRawRR.removeAll(keepingCapacity: true)

        onSnapshot(snapshot)
    }
}
