import Foundation

/// Aggregates real-time beats, ECG quality, accelerometer activity, and respiration
/// into fixed-length (default 30 s) `EpochSummary` records with `source == .stream`.
struct EpochAggregator {
    var epochDuration: Double

    private var currentStart: Timestamp?
    private var completedEpochs: [EpochSummary] = []

    // Current epoch accumulators
    private var cleanRRs: [Double] = []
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
        advanceIfNeeded(to: t)
        totalEcgSamples += 1
        if isArtifact {
            artifactEcgSamples += 1
        }
    }

    mutating func recordBeat(_ beat: Beat) {
        advanceIfNeeded(to: beat.t)
        totalBeats += 1
        switch beat.cls {
        case .normal:
            if let rr = beat.rrMs, rr >= 250.0 && rr <= 2500.0 {
                cleanRRs.append(rr)
            }
        case .ves:
            vesCount += 1
        case .sves:
            svesCount += 1
        case .artifact:
            artifactBeats += 1
        case .unknown:
            if let rr = beat.rrMs, rr >= 250.0 && rr <= 2500.0 {
                cleanRRs.append(rr)
            }
        }
    }

    mutating func recordActivity(_ devMG: Double, respirationRate: Double?, at t: Timestamp) {
        advanceIfNeeded(to: t)
        activitySum += devMG
        activityCount += 1
        if let resp = respirationRate {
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

        if !cleanRRs.isEmpty {
            let filtered = RRBackupAnalyzer.filterJumpOutliers(cleanRRs)
            let useRRs = filtered.isEmpty ? cleanRRs : filtered
            let meanRR = useRRs.reduce(0.0, +) / Double(useRRs.count)
            meanHR = meanRR > 1.0 ? (60_000.0 / meanRR) : nil
            if let maxRR = useRRs.max(), maxRR > 1.0 {
                minHR = 60_000.0 / maxRR
            } else {
                minHR = nil
            }
            if useRRs.count >= 6, let rawRmssd = HRVCalculator.rmssd(useRRs) {
                rmssd = min(180.0, rawRmssd)
            } else {
                rmssd = nil
            }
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
            resp = estimateRespirationFromRSA(cleanRRs)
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
        cleanRRs.removeAll(keepingCapacity: true)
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

    /// Fallback respiration rate estimation (breaths/min) from RSA oscillation of clean RR intervals
    /// when chest accelerometer respiration is unavailable.
    private func estimateRespirationFromRSA(_ rrs: [Double]) -> Double? {
        let filtered = RRBackupAnalyzer.filterJumpOutliers(rrs)
        guard filtered.count >= 16 else { return nil }

        // Need clear RSA modulation (SD >= 12 ms) and total span >= 15 s
        let totalSpanSec = filtered.reduce(0.0, +) / 1000.0
        guard totalSpanSec >= 15.0 else { return nil }

        let mean = filtered.reduce(0.0, +) / Double(filtered.count)
        let variance = filtered.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) } / Double(filtered.count)
        let std = variance.squareRoot()
        guard std >= 12.0 else { return nil }

        // Count local maxima separated by >= 1.8 s (max ~33 breaths/min)
        var tCursor = 0.0
        var times: [Double] = []
        times.reserveCapacity(filtered.count)
        for rr in filtered {
            tCursor += rr / 1000.0
            times.append(tCursor)
        }

        var peakTimes: [Double] = []
        let minSep = 1.8
        for i in 1..<(filtered.count - 1) {
            if filtered[i] > filtered[i - 1] && filtered[i] >= filtered[i + 1] && (filtered[i] - mean) > 0.25 * std {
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
