import Foundation

/// Aggregates real-time beats, ECG quality, accelerometer activity, and respiration
/// into fixed-length (default 30 s) `EpochSummary` records with `source == .stream`.
struct EpochAggregator {
    private struct Bucket {
        let start: Timestamp
        var rawBeatRRs: [Double] = []
        var beatIsNormal: [Bool] = []
        var vesCount: Int = 0
        var svesCount: Int = 0
        var totalBeats: Int = 0
        var artifactBeats: Int = 0
        var totalEcgSamples: Int = 0
        var artifactEcgSamples: Int = 0
        var activitySum: Double = 0
        var activityCount: Int = 0
        var respSum: Double = 0
        var respCount: Int = 0
        var accXSum: Double = 0
        var accYSum: Double = 0
        var accZSum: Double = 0
        var accVecCount: Int = 0
    }

    var epochDuration: Double
    /// Grace window after an epoch's end before finalizing it, so 1-beat-lookahead beats (~1.1-2.5 s late)
    /// and slightly delayed BLE ACC packets still land in their true epoch instead of being dropped.
    private let finalizeGraceSeconds: Double = 3.0

    private var previousBucket: Bucket?
    private var currentBucket: Bucket?
    private var completedEpochs: [EpochSummary] = []
    private var lastBeatWasNormal: Bool = false

    init(epochDuration: Double) {
        self.epochDuration = max(1.0, epochDuration)
    }

    mutating func recordEcgSample(at t: Timestamp, isArtifact: Bool) {
        guard t.isFinite else { return }
        advanceIfNeeded(to: t)
        if var prev = previousBucket, t >= prev.start, t < prev.start + epochDuration {
            prev.totalEcgSamples += 1
            if isArtifact { prev.artifactEcgSamples += 1 }
            previousBucket = prev
            return
        }
        guard var cur = currentBucket, t >= cur.start else { return }
        cur.totalEcgSamples += 1
        if isArtifact { cur.artifactEcgSamples += 1 }
        currentBucket = cur
    }

    mutating func recordBeat(_ beat: Beat) {
        guard beat.t.isFinite else { return }
        advanceIfNeeded(to: beat.t)

        let isNormalClass = (beat.cls == .normal || beat.cls == .unknown)
        let isValidNN = isNormalClass && lastBeatWasNormal && (beat.rrMs?.isFinite == true)
        lastBeatWasNormal = isNormalClass

        func applyBeat(to bucket: inout Bucket) {
            bucket.totalBeats += 1
            switch beat.cls {
            case .normal, .unknown:
                // Always append a placeholder when rrMs is nil or preceded by ectopy/artifact
                // so physical beat adjacency is preserved and compensatory pauses never leak into RMSSD.
                bucket.rawBeatRRs.append(isValidNN ? (beat.rrMs ?? 0) : (beat.rrMs ?? 0))
                bucket.beatIsNormal.append(isValidNN)
            case .ves:
                bucket.vesCount += 1
                bucket.rawBeatRRs.append(beat.rrMs ?? 0)
                bucket.beatIsNormal.append(false)
            case .sves:
                bucket.svesCount += 1
                bucket.rawBeatRRs.append(beat.rrMs ?? 0)
                bucket.beatIsNormal.append(false)
            case .artifact:
                bucket.artifactBeats += 1
                bucket.rawBeatRRs.append(beat.rrMs ?? 0)
                bucket.beatIsNormal.append(false)
            }
        }

        if var prev = previousBucket, beat.t >= prev.start, beat.t < prev.start + epochDuration {
            applyBeat(to: &prev)
            previousBucket = prev
            return
        }
        guard var cur = currentBucket, beat.t >= cur.start else { return }
        applyBeat(to: &cur)
        currentBucket = cur
    }

    mutating func recordActivity(
        _ devMG: Double,
        respirationRate: Double?,
        accX: Double? = nil,
        accY: Double? = nil,
        accZ: Double? = nil,
        at t: Timestamp
    ) {
        guard t.isFinite else { return }
        advanceIfNeeded(to: t)

        func applyActivity(to bucket: inout Bucket) {
            if devMG.isFinite {
                bucket.activitySum += max(0.0, devMG)
                bucket.activityCount += 1
            }
            if let resp = respirationRate, resp.isFinite, resp > 0 {
                bucket.respSum += resp
                bucket.respCount += 1
            }
            if let x = accX, let y = accY, let z = accZ, x.isFinite, y.isFinite, z.isFinite {
                bucket.accXSum += x
                bucket.accYSum += y
                bucket.accZSum += z
                bucket.accVecCount += 1
            }
        }

        if var prev = previousBucket, t >= prev.start, t < prev.start + epochDuration {
            applyActivity(to: &prev)
            previousBucket = prev
            return
        }
        guard var cur = currentBucket, t >= cur.start else { return }
        applyActivity(to: &cur)
        currentBucket = cur
    }

    mutating func drainEpochs() -> [EpochSummary] {
        let out = completedEpochs
        completedEpochs.removeAll(keepingCapacity: true)
        return out
    }

    private mutating func advanceIfNeeded(to t: Timestamp) {
        // Finalize previous bucket once the grace window has elapsed
        if let prev = previousBucket, t >= prev.start + epochDuration + finalizeGraceSeconds {
            completedEpochs.append(buildSummary(from: prev))
            previousBucket = nil
        }

        guard let cur = currentBucket else {
            currentBucket = Bucket(start: t)
            return
        }
        guard t >= cur.start + epochDuration else { return }

        // If a previous bucket is still pending, finalize it immediately before rolling over
        if let prev = previousBucket {
            completedEpochs.append(buildSummary(from: prev))
            previousBucket = nil
        }

        let nextStart = cur.start + epochDuration
        if (t - nextStart) < epochDuration {
            // Keep `cur` open during the grace window for slightly late lookahead beats / ACC packets
            if t >= nextStart + finalizeGraceSeconds {
                completedEpochs.append(buildSummary(from: cur))
            } else {
                previousBucket = cur
            }
            currentBucket = Bucket(start: nextStart)
        } else {
            // Large gap: finalize `cur` immediately and start fresh at `t`
            completedEpochs.append(buildSummary(from: cur))
            currentBucket = Bucket(start: t)
        }
    }

    private func buildSummary(from bucket: Bucket) -> EpochSummary {
        let meanHR: Double?
        let minHR: Double?
        let rmssd: Double?

        if !bucket.rawBeatRRs.isEmpty {
            var valid = RRFiltering.validityFlags(for: bucket.rawBeatRRs)
            for i in 0..<min(valid.count, bucket.beatIsNormal.count) where !bucket.beatIsNormal[i] {
                valid[i] = false
            }
            let stats = RRFiltering.hrStats(rrs: bucket.rawBeatRRs, valid: valid)
            meanHR = stats.meanHR
            minHR = stats.minHR
            rmssd = RRFiltering.pairMaskedRMSSD(rrs: bucket.rawBeatRRs, valid: valid, epochSeconds: epochDuration)
        } else {
            meanHR = nil
            minHR = nil
            rmssd = nil
        }

        let activity = bucket.activityCount > 0 ? (bucket.activitySum / Double(bucket.activityCount)) : nil
        let resp: Double?
        if bucket.respCount > 0 {
            resp = bucket.respSum / Double(bucket.respCount)
        } else {
            resp = estimateCausalRespirationFromRSA(bucket.rawBeatRRs, normalMask: bucket.beatIsNormal)
        }

        let artifactFraction: Double
        if bucket.totalEcgSamples > 0 {
            artifactFraction = min(1.0, max(0.0, Double(bucket.artifactEcgSamples) / Double(bucket.totalEcgSamples)))
        } else if bucket.totalBeats > 0 {
            artifactFraction = min(1.0, max(0.0, Double(bucket.artifactBeats) / Double(bucket.totalBeats)))
        } else {
            artifactFraction = 0.0
        }

        let position: SleepPosition? = {
            guard bucket.accVecCount >= 5 else { return nil }
            let n = Double(bucket.accVecCount)
            let mx = bucket.accXSum / n
            let my = bucket.accYSum / n
            let mz = bucket.accZSum / n
            let mag = (mx * mx + my * my + mz * mz).squareRoot()
            guard mag >= 500.0 else { return nil }
            let ax = abs(mx), ay = abs(my), az = abs(mz)
            if ax >= 650.0 && ax >= ay && ax >= az {
                return .upright
            } else if az >= ay {
                return mz >= 0 ? .back : .stomach
            } else {
                return my >= 0 ? .leftSide : .rightSide
            }
        }()

        return EpochSummary(
            start: bucket.start,
            duration: epochDuration,
            meanHR: meanHR,
            minHR: minHR,
            rmssd: rmssd,
            activity: activity,
            respirationRate: resp,
            vesCount: bucket.vesCount,
            svesCount: bucket.svesCount,
            artifactFraction: artifactFraction,
            source: .stream,
            sleepPosition: position
        )
    }

    mutating func reset() {
        previousBucket = nil
        currentBucket = nil
        completedEpochs.removeAll()
        lastBeatWasNormal = false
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
