import Foundation

/// Aggregates real-time beats, ECG quality, accelerometer activity, and respiration
/// into fixed-length (default 30 s) `EpochSummary` records with `source == .stream`.
struct EpochAggregator {
    var epochDuration: Double

    private var currentStart: Timestamp?
    private var completedEpochs: [EpochSummary] = []

    // Current epoch accumulators
    // Keep ALL beat RRs in physical order with an `isNormal` mask so `pairMaskedRMSSD`
    // NEVER computes successive differences across skipped ectopic or artifact beats.
    private var rawBeatRRs: [Double] = []
    private var beatIsNormal: [Bool] = []
    private var vesCount: Int = 0
    private var svesCount: Int = 0
    private var totalBeats: Int = 0
    private var artifactBeats: Int = 0
    private var totalEcgSamples: Int = 0
    private var artifactEcgSamples: Int = 0
    private var activitySum: Double = 0
    private var activityCount: Int = 0
    private var respSum: Double = 0
    private var respCount: Int = 0

    init(epochDuration: Double) {
        self.epochDuration = max(1.0, epochDuration)
    }

    mutating func recordEcgSample(at t: Timestamp, isArtifact: Bool) {
        guard t.isFinite else { return }
        if let start = currentStart, t < start { return }
        advanceIfNeeded(to: t)
        totalEcgSamples += 1
        if isArtifact {
            artifactEcgSamples += 1
        }
    }

    mutating func recordBeat(_ beat: Beat) {
        guard beat.t.isFinite else { return }
        if let start = currentStart, beat.t < start { return }
        advanceIfNeeded(to: beat.t)
        totalBeats += 1
        switch beat.cls {
        case .normal:
            if let rr = beat.rrMs, rr.isFinite {
                rawBeatRRs.append(rr)
                beatIsNormal.append(true)
            }
        case .ves:
            vesCount += 1
            rawBeatRRs.append(beat.rrMs ?? 0)
            beatIsNormal.append(false)
        case .sves:
            svesCount += 1
            rawBeatRRs.append(beat.rrMs ?? 0)
            beatIsNormal.append(false)
        case .artifact:
            artifactBeats += 1
            rawBeatRRs.append(beat.rrMs ?? 0)
            beatIsNormal.append(false)
        case .unknown:
            if let rr = beat.rrMs, rr.isFinite {
                rawBeatRRs.append(rr)
                beatIsNormal.append(true)
            }
        }
    }

    mutating func recordActivity(_ devMG: Double, respirationRate: Double?, at t: Timestamp) {
        guard t.isFinite else { return }
        if let start = currentStart, t < start { return }
        advanceIfNeeded(to: t)
        if devMG.isFinite {
            activitySum += max(0.0, devMG)
            activityCount += 1
        }
        if let resp = respirationRate, resp.isFinite, resp > 0 {
            respSum += resp
            respCount += 1
        }
    }

    mutating func drainEpochs() -> [EpochSummary] {
        let out = completedEpochs
        completedEpochs.removeAll(keepingCapacity: true)
        return out
    }

    private mutating func advanceIfNeeded(to t: Timestamp) {
        guard let start = currentStart else {
            currentStart = t
            return
        }
        guard t >= start + epochDuration else { return }

        finalizeCurrentEpoch(start: start)

        // Advance cleanly without generating empty epochs across large gaps
        let nextStart = start + epochDuration
        if (t - nextStart) < epochDuration {
            currentStart = nextStart
        } else {
            currentStart = t
        }
    }

    private mutating func finalizeCurrentEpoch(start: Timestamp) {
        let meanHR: Double?
        let minHR: Double?
        let rmssd: Double?

        if !rawBeatRRs.isEmpty {
            var valid = RRFiltering.validityFlags(for: rawBeatRRs)
            for i in 0..<min(valid.count, beatIsNormal.count) where !beatIsNormal[i] {
                valid[i] = false
            }
            let stats = RRFiltering.hrStats(rrs: rawBeatRRs, valid: valid)
            meanHR = stats.meanHR
            minHR = stats.minHR
            rmssd = RRFiltering.pairMaskedRMSSD(rrs: rawBeatRRs, valid: valid, epochSeconds: epochDuration)
        } else {
            meanHR = nil
            minHR = nil
            rmssd = nil
        }

        let activity = activityCount > 0 ? (activitySum / Double(activityCount)) : nil
        let resp: Double?
        if respCount > 0 {
            resp = respSum / Double(respCount)
        } else {
            resp = estimateCausalRespirationFromRSA(rawBeatRRs, normalMask: beatIsNormal)
        }

        let artifactFraction: Double
        if totalEcgSamples > 0 {
            artifactFraction = min(1.0, max(0.0, Double(artifactEcgSamples) / Double(totalEcgSamples)))
        } else if totalBeats > 0 {
            artifactFraction = min(1.0, max(0.0, Double(artifactBeats) / Double(totalBeats)))
        } else {
            artifactFraction = 0.0
        }

        completedEpochs.append(EpochSummary(
            start: start,
            duration: epochDuration,
            meanHR: meanHR,
            minHR: minHR,
            rmssd: rmssd,
            activity: activity,
            respirationRate: resp,
            vesCount: vesCount,
            svesCount: svesCount,
            artifactFraction: artifactFraction,
            source: .stream
        ))

        clearAccumulators()
    }

    private mutating func clearAccumulators() {
        rawBeatRRs.removeAll(keepingCapacity: true)
        beatIsNormal.removeAll(keepingCapacity: true)
        vesCount = 0
        svesCount = 0
        totalBeats = 0
        artifactBeats = 0
        totalEcgSamples = 0
        artifactEcgSamples = 0
        activitySum = 0
        activityCount = 0
        respSum = 0
        respCount = 0
    }

    mutating func reset() {
        currentStart = nil
        completedEpochs.removeAll()
        clearAccumulators()
    }

    /// Lightweight causal RSA respiration fallback for live epochs when ACC respiration is absent.
    /// Batch overnight analysis replaces this with zero-phase `filtfilt` via `RSARespirationEstimator`.
    private func estimateCausalRespirationFromRSA(_ rrs: [Double], normalMask: [Bool]) -> Double? {
        var valid = RRFiltering.validityFlags(for: rrs)
        for i in 0..<min(valid.count, normalMask.count) where !normalMask[i] {
            valid[i] = false
        }
        var clean: [Double] = []
        clean.reserveCapacity(rrs.count)
        for i in 0..<rrs.count where valid[i] {
            clean.append(rrs[i])
        }
        guard clean.count >= 16 else { return nil }

        let totalSpanSec = clean.reduce(0.0, +) / 1000.0
        guard totalSpanSec >= 15.0 else { return nil }

        let mean = clean.reduce(0.0, +) / Double(clean.count)
        let variance = clean.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(clean.count)
        let std = variance.squareRoot()
        guard std >= 8.0 else { return nil }

        var tCursor = 0.0
        var times: [Double] = []
        times.reserveCapacity(clean.count)
        for rr in clean {
            tCursor += rr / 1000.0
            times.append(tCursor)
        }

        var peakTimes: [Double] = []
        let hrHz = mean > 1.0 ? (1000.0 / mean) : 1.0
        let minSep = max(1.8, 2.0 / max(0.3, hrHz)) // respect Nyquist
        for i in 1..<(clean.count - 1) {
            if clean[i] > clean[i - 1] && clean[i] >= clean[i + 1] && (clean[i] - mean) > 0.25 * std {
                if let last = peakTimes.last {
                    if (times[i] - last) >= minSep {
                        peakTimes.append(times[i])
                    }
                } else {
                    peakTimes.append(times[i])
                }
            }
        }
        guard peakTimes.count >= 3 else { return nil }
        let span = peakTimes[peakTimes.count - 1] - peakTimes[0]
        guard span >= 8.0 else { return nil }
        let bpm = (Double(peakTimes.count - 1) / span) * 60.0
        return (bpm >= 6.0 && bpm <= 30.0) ? bpm : nil
    }
}
