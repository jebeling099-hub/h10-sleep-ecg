import Foundation

public struct AnalyzerOutput: Sendable {
    public var beats: [Beat]
    public var events: [RhythmEvent]
    public init(beats: [Beat] = [], events: [RhythmEvent] = []) {
        self.beats = beats
        self.events = events
    }
}

/// Not thread-safe. The app calls it from ONE serial queue.
public final class RealtimeAnalyzer {
    public var config: AnalyzerConfig {
        didSet {
            arrhythmiaDetector.config = config
            artifactDetector.updatePauseSeconds(config.pauseSeconds)
            epochAggregator.epochDuration = config.epochSeconds
        }
    }

    /// When `true`, `.tachycardia` events and `ongoingConditions` are suppressed
    /// (exercise HR is normal), while VES/SVES/AFib/pause/bradycardia continue running.
    public var isActivityActive: Bool = false {
        didSet {
            arrhythmiaDetector.isActivityActive = isActivityActive
            artifactDetector.isActivityActive = isActivityActive
        }
    }

    private var rPeakDetector: RPeakDetector
    private var artifactDetector: ArtifactDetector
    private var beatClassifier: BeatClassifier
    private var arrhythmiaDetector: ArrhythmiaDetector
    private var hrvTracker: HRVTracker
    private var respActivity: RespirationActivityAnalyzer
    private var runningDynamics: RunningDynamicsAnalyzer
    private var epochAggregator: EpochAggregator

    // ~65 s ECG ring buffer and beat history for snippet capture & pause gap verification
    private var ecgBuffer: RingBuffer<ECGSample>
    private var beatHistory = Deque<Beat>()

    // Dedicated 25 Hz Butterworth high-pass filter + 2 s indexed ring buffer for true EMG measurement
    private var emgHP: BiquadFilter
    private var emgBuffer: RingBuffer<(index: Int64, value: Double)>

    // Pending R-peaks waiting a few samples so ±100 ms QRS window is fully available
    private var pendingPeaks = Deque<DetectedRPeak>()

    // Live metrics & recent normal R-peak amplitudes for missed-beat pause verification
    private var recentNormalRRs: RingBuffer<Double>
    private var recentNormalAmplitudes: RingBuffer<Double>
    private var lastEcgTime: Timestamp?
    private var lastFallbackBeatTime: Timestamp?
    private var lastValidHRBeatTime: Timestamp?

    // PR-segment and pre-QRS EMG sample offsets (computed from ecgSampleRate)
    private let prStartOffset: Int
    private let prEndOffset: Int
    private let preQrsStartOffset: Int
    private let preQrsEndOffset: Int

    public init(config: AnalyzerConfig = .default) {
        self.config = config
        self.rPeakDetector = RPeakDetector(sampleRate: config.ecgSampleRate)
        self.artifactDetector = ArtifactDetector(sampleRate: config.ecgSampleRate, pauseSeconds: config.pauseSeconds)
        self.beatClassifier = BeatClassifier(sampleRate: config.ecgSampleRate)
        self.arrhythmiaDetector = ArrhythmiaDetector(config: config)
        self.hrvTracker = HRVTracker()
        self.respActivity = RespirationActivityAnalyzer(sampleRate: config.accSampleRate)
        self.runningDynamics = RunningDynamicsAnalyzer(sampleRate: config.accSampleRate)
        self.epochAggregator = EpochAggregator(epochDuration: config.epochSeconds)

        let ecgBufCap = max(130, Int(ceil(65.0 * config.ecgSampleRate)))
        self.ecgBuffer = RingBuffer<ECGSample>(capacity: ecgBufCap)
        self.recentNormalRRs = RingBuffer<Double>(capacity: 5)
        self.recentNormalAmplitudes = RingBuffer<Double>(capacity: 15)

        let fs = max(1.0, config.ecgSampleRate)
        self.emgHP = BiquadFilter.butterworthHighpass(cutoffHz: min(25.0, fs * 0.4), sampleRate: fs)
        // Match RPeakDetector's 4.0 s search-back buffer so pre-QRS EMG (-150 ms) is still present for rescued beats
        self.emgBuffer = RingBuffer<(index: Int64, value: Double)>(capacity: max(130, Int(ceil(4.0 * fs))))
        self.prStartOffset = -Int(round(0.220 * fs))
        self.prEndOffset = -Int(round(0.050 * fs))
        self.preQrsStartOffset = -Int(round(0.150 * fs))
        self.preQrsEndOffset = -Int(round(0.040 * fs))
    }

    /// Feed ECG in arrival order (130 Hz). Returns newly detected/classified beats and
    /// newly COMPLETED events. Events carry a snippet (pre/post seconds) and are therefore
    /// emitted with a delay of about `snippetPostSeconds`.
    public func process(ecg: [ECGSample]) -> AnalyzerOutput {
        guard !ecg.isEmpty else { return AnalyzerOutput() }

        var newBeats: [Beat] = []
        var newEvents: [RhythmEvent] = []
        let halfWin = Int64(beatClassifier.halfWindowSamples)

        for sample in ecg {
            lastEcgTime = sample.t
            ecgBuffer.append(sample)

            let sampleIsArtifact = artifactDetector.processSample(sample)
            epochAggregator.recordEcgSample(at: sample.t, isArtifact: sampleIsArtifact)

            let peaks = rPeakDetector.process(sample)
            let emgVal = emgHP.process(Double(sample.uV))
            emgBuffer.append((index: rPeakDetector.currentSampleIndex, value: emgVal))
            for peak in peaks {
                pendingPeaks.append(peak)
            }

            // Classify any pending peaks whose ±100 ms waveform is now complete
            while let nextPeak = pendingPeaks.first,
                  rPeakDetector.currentSampleIndex >= nextPeak.sampleIndex + halfWin {
                pendingPeaks.popFirst()
                let wave = rPeakDetector.extractWaveform(
                    centerIndex: nextPeak.sampleIndex,
                    halfWindow: beatClassifier.halfWindowSamples
                )
                let prSeg = rPeakDetector.extractSegment(
                    centerIndex: nextPeak.sampleIndex,
                    startOffset: prStartOffset,
                    endOffset: prEndOffset
                )
                let preQrsEmgSeg = extractEmgSegment(
                    centerIndex: nextPeak.sampleIndex,
                    startOffset: preQrsStartOffset,
                    endOffset: preQrsEndOffset
                )
                let isArt = artifactDetector.evaluateBeat(
                    at: nextPeak.timestamp,
                    amplitudeUV: nextPeak.amplitudeUV,
                    rrMs: nextPeak.rrMs
                )
                if let result = beatClassifier.processCandidate(
                    peak: nextPeak,
                    waveform: wave,
                    prSegment: prSeg,
                    preQrsEmgSegment: preQrsEmgSeg,
                    isArtifact: isArt,
                    signalQuality: artifactDetector.signalQuality,
                    movementMG: respActivity.currentMovementMG,
                    strictness: config.detectionStrictness
                ) {
                    handleClassifiedBeat(
                        result.beat,
                        prSegment: result.prSegment,
                        signalQuality: result.signalQuality,
                        movementMG: result.movementMG,
                        hasECG: true
                    )
                    newBeats.append(result.beat)
                }
            }
        }

        if let currentTime = lastEcgTime {
            while let first = beatHistory.first, (currentTime - first.t) > 65.0 {
                beatHistory.popFirst()
            }

            let ready = arrhythmiaDetector.drainReadyEvents(currentTime: currentTime) { [weak self] start, end in
                self?.buildSnippet(start: start, end: end)
            }
            newEvents.append(contentsOf: ready)
        }

        return AnalyzerOutput(beats: newBeats, events: newEvents)
    }

    /// Accelerometer (25 Hz, milli-g) – used for movement, respiration, artifact detection.
    public func process(acc: [ACCSample]) {
        guard !acc.isEmpty else { return }
        for sample in acc {
            let dev = respActivity.process(sample)
            runningDynamics.process(sample)
            artifactDetector.updateMovement(mg: respActivity.currentMovementMG, at: sample.t)
            epochAggregator.recordActivity(
                dev,
                respirationRate: respActivity.currentRespirationRate,
                accX: Double(sample.x),
                accY: Double(sample.y),
                accZ: Double(sample.z),
                at: sample.t
            )
        }
    }

    /// RR from the standard HR service. Used only as fallback when no ECG is flowing
    /// (e.g. ECG stream not started yet). May return events (e.g. pause, brady/tachy).
    public func process(rr: [RRInterval]) -> AnalyzerOutput {
        guard !rr.isEmpty else { return AnalyzerOutput() }

        var newBeats: [Beat] = []
        var newEvents: [RhythmEvent] = []

        for interval in rr {
            if let ecgT = lastEcgTime, (interval.t - ecgT) < 5.0 {
                continue
            }

            let isPlausible = interval.ms >= 200.0 && interval.ms <= 15_000.0
            let cls: BeatClass = isPlausible ? .normal : .artifact
            let beat = Beat(t: interval.t, rrMs: interval.ms, amplitudeUV: 0, cls: cls)
            lastFallbackBeatTime = interval.t
            handleClassifiedBeat(
                beat,
                prSegment: nil,
                signalQuality: .good,
                movementMG: respActivity.currentMovementMG,
                hasECG: false
            )
            newBeats.append(beat)
        }

        if let t = lastFallbackBeatTime {
            let ready = arrhythmiaDetector.drainReadyEvents(currentTime: t) { _, _ in nil }
            newEvents.append(contentsOf: ready)
        }

        return AnalyzerOutput(beats: newBeats, events: newEvents)
    }

    public var currentHeartRate: Double? {
        guard !recentNormalRRs.isEmpty else { return nil }
        // Guard against stale/frozen HR if no clean beat arrived within the last 6 seconds
        if let lastValid = lastValidHRBeatTime {
            let latestRef = max(lastEcgTime ?? 0, lastFallbackBeatTime ?? 0)
            if latestRef > 0 && (latestRef - lastValid) > 6.0 {
                return nil
            }
        }
        var vals = recentNormalRRs.toArray()
        vals.sort()
        let median = vals[vals.count / 2]
        guard median > 1.0 else { return nil }
        return 60_000.0 / median
    }

    public var currentHRV: HRVMetrics? {
        hrvTracker.currentHRV
    }

    public var signalQuality: SignalQuality {
        artifactDetector.signalQuality
    }

    public var currentRespirationRate: Double? {
        respActivity.currentRespirationRate
    }

    public var currentCadenceSPM: Double? {
        runningDynamics.currentCadenceSPM
    }

    public var currentVerticalOscillationCm: Double? {
        runningDynamics.currentVerticalOscillationCm
    }

    public var currentBalanceLeftPercent: Double? {
        runningDynamics.currentBalanceLeftPercent
    }

    /// Conditions currently active (e.g. .afibSuspected, .tachycardia) for live display.
    public var ongoingConditions: Set<RhythmEventType> {
        arrhythmiaDetector.ongoingConditions
    }

    /// Completed 30-s epochs since the last call (always produced while data flows).
    public func drainEpochs() -> [EpochSummary] {
        epochAggregator.drainEpochs()
    }

    /// Discard internal buffers (e.g. after reconnect gap > 5 s).
    public func reset() {
        rPeakDetector.reset()
        artifactDetector.reset()
        beatClassifier.reset()
        arrhythmiaDetector.reset()
        hrvTracker.reset()
        respActivity.reset()
        runningDynamics.reset()
        epochAggregator.reset()
        ecgBuffer.removeAll()
        emgHP.reset()
        emgBuffer.removeAll()
        beatHistory.removeAll()
        pendingPeaks.removeAll()
        recentNormalRRs.removeAll()
        recentNormalAmplitudes.removeAll()
        lastEcgTime = nil
        lastFallbackBeatTime = nil
        lastValidHRBeatTime = nil
    }

    // MARK: - Internal helpers

    private func handleClassifiedBeat(
        _ beat: Beat,
        prSegment: [Double]?,
        signalQuality beatQuality: SignalQuality,
        movementMG beatMovementMG: Double,
        hasECG: Bool
    ) {
        if hasECG {
            beatHistory.append(beat)
        }
        if beat.cls == .normal, let rr = beat.rrMs, rr.isFinite, rr >= RRFiltering.minPhysiologicalRRMs && rr <= RRFiltering.maxPhysiologicalRRMs {
            recentNormalRRs.append(rr)
            lastValidHRBeatTime = beat.t
        }
        if hasECG && beat.cls == .normal {
            let absAmp = beat.amplitudeUV == Int32.min ? Double(Int32.max) : Double(abs(beat.amplitudeUV))
            if absAmp >= 50.0 {
                recentNormalAmplitudes.append(absAmp)
            }
        }
        hrvTracker.processBeat(beat)
        epochAggregator.recordBeat(beat)
        let quality: SignalQuality = hasECG ? beatQuality : .good
        arrhythmiaDetector.processBeat(
            beat,
            prSegment: prSegment,
            signalQuality: quality,
            hasECG: hasECG
        ) { [weak self] gapStart, gapEnd in
            guard let self = self else { return true }
            return hasECG ? self.verifyCleanPauseGap(
                start: gapStart,
                end: gapEnd,
                beatQuality: beatQuality,
                beatMovementMG: beatMovementMG
            ) : true
        }
    }

    /// Inspect raw ECG inside `(start + 0.25 ... end - 0.25)` to verify a pause is genuine:
    /// suppress if there is an undetected R-like peak (> 35% median R-peak amplitude),
    /// saturation, poor/no-contact, strap-slip baseline shift, electrode-pop step, or movement.
    private func verifyCleanPauseGap(
        start: Timestamp,
        end: Timestamp,
        beatQuality: SignalQuality,
        beatMovementMG: Double
    ) -> Bool {
        guard beatQuality != .noContact && beatQuality != .poor else { return false }
        // Brief chest-strap slips typically produce 50-150 mg ACC bursts; genuine pauses are still.
        guard beatMovementMG <= 80.0 else { return false }

        let innerStart = start + 0.25
        let innerEnd = end - 0.25
        guard innerEnd > innerStart, !ecgBuffer.isEmpty else { return false }

        var gapSamples: [(t: Timestamp, uV: Double)] = []
        var minUV = Double.infinity
        var maxUV = -Double.infinity
        let n = ecgBuffer.count
        for i in 0..<n {
            let s = ecgBuffer[i]
            if s.t >= innerStart && s.t <= innerEnd {
                let absUV = s.uV == Int32.min ? Int32.max : abs(s.uV)
                if absUV >= 25_000 { return false } // saturation inside gap
                let val = Double(s.uV)
                if val < minUV { minUV = val }
                if val > maxUV { maxUV = val }
                gapSamples.append((t: s.t, uV: val))
            }
        }
        // Require at least 50% ECG sample coverage inside the gap so BLE packet drops never emit false pauses
        let expectedSamples = max(5, Int(floor((innerEnd - innerStart) * config.ecgSampleRate * 0.50)))
        guard gapSamples.count >= expectedSamples else { return false }

        let medAmp = medianNormalAmplitude() ?? 500.0

        // Reject near-dead lifted-electrode flatline when accompanied by strap movement
        if (maxUV - minUV) < 15.0 && beatMovementMG > 20.0 {
            return false
        }

        // Robust piecewise-median linear detrending (immune to T-wave tail near innerStart and P-wave near innerEnd)
        // so slow breathing baseline wander never masks a true cardiac pause while still catching missed R-peaks.
        let quarter = max(1, gapSamples.count / 4)
        let leftSlice = gapSamples.prefix(quarter)
        let rightSlice = gapSamples.suffix(quarter)
        let leftSorted = leftSlice.map(\.uV).sorted()
        let rightSorted = rightSlice.map(\.uV).sorted()
        let leftBase = leftSorted[leftSorted.count / 2]
        let rightBase = rightSorted[rightSorted.count / 2]

        // Sharp DC baseline shift across the gap strongly indicates a strap slip / contact shift, not a pause
        if abs(rightBase - leftBase) > max(400.0, 0.60 * medAmp) {
            return false
        }

        let leftT = leftSlice[leftSlice.index(leftSlice.startIndex, offsetBy: leftSlice.count / 2)].t
        let rightT = rightSlice[rightSlice.index(rightSlice.startIndex, offsetBy: rightSlice.count / 2)].t
        let dtSpan = max(1e-6, rightT - leftT)
        let missedBeatThreshold = 0.35 * medAmp
        let stepPopThreshold = max(220.0, 0.35 * medAmp)

        for i in 0..<gapSamples.count {
            let item = gapSamples[i]
            if i > 0 && abs(item.uV - gapSamples[i - 1].uV) > stepPopThreshold {
                return false // sudden electrode-pop step or steep missed QRS slope
            }
            let frac = min(1.0, max(0.0, (item.t - leftT) / dtSpan))
            let trend = leftBase + frac * (rightBase - leftBase)
            if abs(item.uV - trend) > missedBeatThreshold {
                return false // likely a missed R-peak, not a true pause
            }
        }
        return true
    }

    private func extractEmgSegment(centerIndex: Int64, startOffset: Int, endOffset: Int) -> [Double]? {
        guard !emgBuffer.isEmpty, startOffset <= endOffset else { return nil }
        let oldestIdx = emgBuffer[0].index
        let newestIdx = emgBuffer[emgBuffer.count - 1].index
        let startIdx = centerIndex + Int64(startOffset)
        let endIdx = centerIndex + Int64(endOffset)
        guard startIdx >= oldestIdx && endIdx <= newestIdx else { return nil }

        let total = endOffset - startOffset + 1
        var out: [Double] = []
        out.reserveCapacity(total)
        let offset = Int(startIdx - oldestIdx)
        for i in 0..<total {
            out.append(emgBuffer[offset + i].value)
        }
        return out
    }

    private func medianNormalAmplitude() -> Double? {
        guard !recentNormalAmplitudes.isEmpty else { return nil }
        var vals = recentNormalAmplitudes.toArray()
        vals.sort()
        return vals[vals.count / 2]
    }

    private func buildSnippet(start: Timestamp, end: Timestamp) -> ECGSnippet? {
        guard !ecgBuffer.isEmpty else { return nil }
        var samplesUV: [Int32] = []
        var actualStart: Timestamp?

        let n = ecgBuffer.count
        for i in 0..<n {
            let s = ecgBuffer[i]
            if s.t >= start && s.t <= end {
                if actualStart == nil { actualStart = s.t }
                samplesUV.append(s.uV)
            }
        }
        guard let snipStart = actualStart, !samplesUV.isEmpty else { return nil }

        var snippetBeats: [Beat] = []
        beatHistory.forEach { beat in
            if beat.t >= snipStart && beat.t <= end {
                snippetBeats.append(beat)
            }
        }

        return ECGSnippet(
            start: snipStart,
            sampleRate: config.ecgSampleRate,
            samplesUV: samplesUV,
            beats: snippetBeats
        )
    }
}
