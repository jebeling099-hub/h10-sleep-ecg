import Foundation

/// Overnight sleep staging and sleep-score calculation from 30-second `EpochSummary` sequences.
/// Iteratively hardened (7-pass review): outlier RMSSD sanitization, circadian night-third weighting,
/// HRV-instability REM vs. deep separation, 4-state Viterbi HMM smoothing, and age-stratified recovery scoring.
public enum SleepAnalyzer {
    /// Backward-compatible entry point using default age (35).
    public static func analyze(epochs: [EpochSummary]) -> SleepAnalysisResult {
        analyze(epochs: epochs, userAge: 35)
    }

    /// Epochs sorted by time, may contain gaps. Returns stages aligned 1:1 with `epochs`.
    public static func analyze(epochs: [EpochSummary], userAge: Int) -> SleepAnalysisResult {
        guard !epochs.isEmpty else {
            return SleepAnalysisResult(
                sleepOnset: nil,
                wakeTime: nil,
                totalSleepMinutes: 0,
                sleepEfficiency: 0,
                stages: [],
                awakeMinutes: 0,
                lightMinutes: 0,
                deepMinutes: 0,
                remMinutes: 0,
                restingHR: nil,
                avgRMSSD: nil,
                avgRespirationRate: nil,
                vesCount: 0,
                svesCount: 0,
                score: 0,
                scoreComponents: [
                    ScoreComponent(name: "Schlafdauer", points: 0, maxPoints: 30),
                    ScoreComponent(name: "Effizienz", points: 0, maxPoints: 20),
                    ScoreComponent(name: "Tiefschlaf", points: 0, maxPoints: 15),
                    ScoreComponent(name: "REM", points: 0, maxPoints: 15),
                    ScoreComponent(name: "Erholung", points: 0, maxPoints: 10),
                    ScoreComponent(name: "Unruhe", points: 0, maxPoints: 10)
                ]
            )
        }

        let n = epochs.count

        // 1. Night baselines & RMSSD outlier sanitization (prevents 300–600 ms contact-loss spikes)
        let cleanHRs = epochs.compactMap { $0.artifactFraction <= 0.5 ? $0.meanHR : nil }.sorted()
        let allHRs = cleanHRs.isEmpty ? epochs.compactMap { $0.meanHR }.sorted() : cleanHRs
        let restingHR = percentile(allHRs, p: 0.10)
        let medianHR = percentile(allHRs, p: 0.50)

        let rawCleanRMSSDs = epochs.compactMap {
            ($0.artifactFraction <= 0.5 && ($0.rmssd ?? 999) <= 180.0) ? $0.rmssd : nil
        }.sorted()
        let fallbackRMSSDs = epochs.compactMap { ($0.rmssd ?? 999) <= 180.0 ? $0.rmssd : nil }.sorted()
        let baseRMSSDs = rawCleanRMSSDs.isEmpty ? fallbackRMSSDs : rawCleanRMSSDs
        let medianRMSSD = percentile(baseRMSSDs, p: 0.50)
        let rmssdCap = min(180.0, max(95.0, (medianRMSSD ?? 40.0) * 2.8))

        let cleanRMSSDPerEpoch: [Double?] = epochs.map { ep in
            guard let r = ep.rmssd, r.isFinite, r > 0 else { return nil }
            if r > rmssdCap || r > 180.0 {
                return nil
            }
            return r
        }

        // 2. Cole-Kripke-like sleep/wake classification
        let weights: [Double] = [0.06, 0.08, 0.12, 0.16, 0.28, 0.18, 0.12] // offsets -4...+2
        var isAwake = Array(repeating: false, count: n)

        for i in 0..<n {
            var weightedAct = 0.0
            var weightSum = 0.0
            var hasActInWindow = false

            for (wIdx, w) in weights.enumerated() {
                let idx = min(n - 1, max(0, i + wIdx - 4))
                if let act = epochs[idx].activity {
                    weightedAct += w * act
                    weightSum += w
                    hasActInWindow = true
                }
            }
            let smoothedAct = (hasActInWindow && weightSum > 0) ? (weightedAct / weightSum) : nil
            let rawAct = epochs[i].activity
            let hr = epochs[i].meanHR

            if let sAct = smoothedAct {
                let highAct = sAct > 30.0 || (rawAct ?? 0) > 45.0
                let elevatedHRWithMove: Bool
                if let h = hr, let med = medianHR {
                    elevatedHRWithMove = (h > med + 12.0 && sAct > 12.0) || (h > med + 18.0)
                } else {
                    elevatedHRWithMove = false
                }
                isAwake[i] = highAct || elevatedHRWithMove
            } else if let h = hr, let med = medianHR {
                isAwake[i] = h > med + 10.0
            } else {
                isAwake[i] = false
            }
        }

        if n >= 3 {
            let copy = isAwake
            for i in 1..<(n - 1) {
                if copy[i - 1] == copy[i + 1] {
                    isAwake[i] = copy[i - 1]
                }
            }
        }

        // 3. Determine sleepOnset and wakeTime (first / last run of >= 3 consecutive sleep epochs)
        let firstSleepIdx = findFirstSleepRun(isAwake: isAwake, minRun: 3) ?? isAwake.firstIndex(of: false)
        let lastSleepIdx = findLastSleepRun(isAwake: isAwake, minRun: 3) ?? isAwake.lastIndex(of: false)

        let sleepOnset: Timestamp?
        let wakeTime: Timestamp?
        if let f = firstSleepIdx, let l = lastSleepIdx, f <= l {
            sleepOnset = epochs[f].start
            wakeTime = epochs[l].start + epochs[l].duration
            for i in 0..<f { isAwake[i] = true }
            if l + 1 < n {
                for i in (l + 1)..<n { isAwake[i] = true }
            }
        } else {
            sleepOnset = nil
            wakeTime = nil
        }

        let sleepPeriodSec = max(1800.0, (wakeTime ?? (epochs.last!.start + epochs.last!.duration)) - (sleepOnset ?? epochs[0].start))

        // 4. Compute emission log-likelihoods for 4 states: [0: awake, 1: light, 2: deep, 3: rem]
        var emissions = Array(repeating: Array(repeating: -10.0, count: 4), count: n)

        for i in 0..<n {
            let ep = epochs[i]
            let rawAct = ep.activity

            if isAwake[i] {
                let strongMove = (rawAct ?? 0) > 40.0
                emissions[i][0] = strongMove ? 4.5 : 2.5
                emissions[i][1] = -2.0
                emissions[i][2] = -6.0
                emissions[i][3] = -5.0
                continue
            }

            let hrStd = localStdDev(epochs: epochs, center: i, radius: 3) { $0.meanHR }
            let rmssdStd = localStdDevValues(cleanRMSSDPerEpoch, center: i, radius: 3)
            let respStd = localStdDev(epochs: epochs, center: i, radius: 3) { $0.respirationRate }

            let hasACC = (rawAct != nil)
            let veryStill = hasACC ? (rawAct! < 10.0) : ((hrStd ?? 2.0) < 1.8)
            let still = hasACC ? (rawAct! < 18.0) : ((hrStd ?? 2.5) < 3.5)

            let sinceOnset = max(0.0, sleepOnset.map { ep.start - $0 } ?? 0.0)
            let progress = min(1.0, max(0.0, sinceOnset / sleepPeriodSec))

            // Circadian / Process-S prior: deep sleep peaks in first third (0...38%), drops sharply after 60%;
            // REM increases across the night (after 45 min) and in later cycles.
            let deepCircadianBias: Double
            if progress < 0.38 {
                deepCircadianBias = 0.8
            } else if progress < 0.60 {
                deepCircadianBias = -0.5
            } else {
                deepCircadianBias = -3.0
            }

            let remCircadianBias: Double
            if sinceOnset < 2700.0 {
                remCircadianBias = -5.0 // no REM within first 45 min
            } else if progress < 0.40 {
                remCircadianBias = -0.3
            } else if progress < 0.70 {
                remCircadianBias = 0.9
            } else {
                remCircadianBias = 1.6
            }

            // Deep evidence: requires BOTH low HR (below median / near resting) AND stable/elevated RMSSD + stillness
            var deepScore = deepCircadianBias
            if veryStill { deepScore += 0.6 } else { deepScore -= 2.8 }
            if let hr = ep.meanHR, let rest = restingHR, let med = medianHR {
                if hr <= rest + 2.5 { deepScore += 1.6 }
                else if hr <= med - 1.5 { deepScore += 0.9 }
                else if hr >= med - 0.5 { deepScore -= 1.4 }
            }
            if let hStd = hrStd {
                if hStd < 1.3 { deepScore += 0.7 }
                else if hStd > 2.4 { deepScore -= 1.8 }
            }
            if let r = cleanRMSSDPerEpoch[i], let medR = medianRMSSD {
                let rStable = (rmssdStd ?? 0) < max(6.0, medR * 0.28)
                if r >= medR * 1.10 && rStable { deepScore += 1.3 }
                else if r >= medR * 0.98 && rStable { deepScore += 0.5 }
                else if !rStable { deepScore -= 1.4 }
            }
            if let rStd = respStd {
                if rStd < 1.0 { deepScore += 0.6 }
                else if rStd > 1.6 { deepScore -= 1.2 }
            }
            if ep.source == .backupRR {
                // Without ACC/respiration, require strict low & steady HR to score deep
                deepScore -= 0.8
            }

            // REM evidence: variable HR, unstable/elevated HRV (RSA), irregular respiration, still, later in night
            var remScore = remCircadianBias
            if !still { remScore -= 2.5 }
            if let hStd = hrStd {
                if hStd >= 2.0 { remScore += 2.0 }
                else if hStd >= 1.3 { remScore += 1.2 }
                else if hStd < 0.9 { remScore -= 1.2 }
            }
            if let rStd = rmssdStd, let medR = medianRMSSD {
                if rStd >= max(6.0, medR * 0.24) { remScore += 1.4 }
            }
            if let hr = ep.meanHR, let med = medianHR {
                if hr >= med + 0.8 { remScore += 0.7 }
                else if let rest = restingHR, hr <= rest + 1.0 { remScore -= 1.2 }
            }
            if let respS = respStd {
                if respS >= 1.2 { remScore += 1.2 }
            }

            // Light sleep acts as the stable default sleep state
            let lightScore = 2.2 + (still ? 0.5 : -0.2)

            emissions[i][0] = -4.0
            emissions[i][1] = lightScore
            emissions[i][2] = deepScore
            emissions[i][3] = remScore
        }

        // 5. Viterbi decoding over 4 states to eliminate 30-s "comb" jumping
        // States: 0=awake, 1=light, 2=deep, 3=rem
        let trans: [[Double]] = [
            // to: awake, light, deep,  rem
            [ 0.0,  -1.8, -6.0, -6.0], // from awake
            [-2.2,   0.0, -2.0, -2.2], // from light
            [-5.0,  -1.8,  0.0, -7.5], // from deep (deep -> rem via light)
            [-4.5,  -1.8, -7.5,  0.0]  // from rem  (rem -> deep via light)
        ]

        var stages: [SleepStage]
        if let f = firstSleepIdx, let l = lastSleepIdx, f <= l {
            stages = Array(repeating: .awake, count: n)
            let len = l - f + 1
            var dp = Array(repeating: Array(repeating: -1e9, count: 4), count: len)
            var back = Array(repeating: Array(repeating: 1, count: 4), count: len)

            for s in 0..<4 {
                dp[0][s] = emissions[f][s]
            }

            if len > 1 {
                for t in 1..<len {
                    let eIdx = f + t
                    for cur in 0..<4 {
                        var bestVal = -1e9
                        var bestPrev = 1
                        for prev in 0..<4 {
                            let cand = dp[t - 1][prev] + trans[prev][cur] + emissions[eIdx][cur]
                            if cand > bestVal {
                                bestVal = cand
                                bestPrev = prev
                            }
                        }
                        dp[t][cur] = bestVal
                        back[t][cur] = bestPrev
                    }
                }
            }

            var bestLast = 1
            var bestEndVal = -1e9
            for s in 0..<4 {
                if dp[len - 1][s] > bestEndVal {
                    bestEndVal = dp[len - 1][s]
                    bestLast = s
                }
            }

            var decoded = Array(repeating: 1, count: len)
            decoded[len - 1] = bestLast
            if len > 1 {
                for t in stride(from: len - 1, through: 1, by: -1) {
                    decoded[t - 1] = back[t][decoded[t]]
                }
            }

            let stateMap: [SleepStage] = [.awake, .light, .deep, .rem]
            for t in 0..<len {
                let st = stateMap[decoded[t]]
                // Never overwrite clear outside-awake or restore awake where emissions clearly indicate awake
                stages[f + t] = isAwake[f + t] ? .awake : st
            }
        } else {
            stages = Array(repeating: .awake, count: n)
        }

        // Smooth isolated <= 2-epoch (< 1 min) non-awake stage islands
        if n >= 5 {
            for _ in 0..<2 {
                let copy = stages
                for i in 1..<(n - 1) {
                    if copy[i] != .awake && copy[i - 1] != .awake && copy[i - 1] == copy[i + 1] {
                        stages[i] = copy[i - 1]
                    }
                }
            }
        }

        // 6. Aggregate durations and robust physiological averages (trimmed median RMSSD)
        var awakeMin = 0.0
        var lightMin = 0.0
        var deepMin = 0.0
        var remMin = 0.0
        var wasoMin = 0.0
        var awakenings = 0

        var sleepRMSSDs: [Double] = []
        var sleepResps: [Double] = []
        var totalVES = 0
        var totalSVES = 0

        for i in 0..<n {
            let durMin = max(0.0, epochs[i].duration) / 60.0
            totalVES += epochs[i].vesCount
            totalSVES += epochs[i].svesCount

            switch stages[i] {
            case .awake:
                awakeMin += durMin
                if let f = firstSleepIdx, let l = lastSleepIdx, i > f && i < l {
                    wasoMin += durMin
                    if stages[i - 1] != .awake {
                        awakenings += 1
                    }
                }
            case .light:
                lightMin += durMin
            case .deep:
                deepMin += durMin
            case .rem:
                remMin += durMin
            }

            if stages[i] != .awake {
                if let r = cleanRMSSDPerEpoch[i] { sleepRMSSDs.append(r) }
                if let resp = epochs[i].respirationRate { sleepResps.append(resp) }
            }
        }

        let totalSleepMin = lightMin + deepMin + remMin
        let totalRecordedMin = awakeMin + totalSleepMin
        let efficiency = totalRecordedMin > 0 ? min(1.0, max(0.0, totalSleepMin / totalRecordedMin)) : 0.0

        let avgRMSSD: Double?
        if !sleepRMSSDs.isEmpty {
            avgRMSSD = percentile(sleepRMSSDs.sorted(), p: 0.50)
        } else {
            avgRMSSD = medianRMSSD
        }

        let avgResp: Double?
        if !sleepResps.isEmpty {
            avgResp = sleepResps.reduce(0.0, +) / Double(sleepResps.count)
        } else {
            let allResps = epochs.compactMap { $0.respirationRate }
            avgResp = !allResps.isEmpty ? (allResps.reduce(0.0, +) / Double(allResps.count)) : nil
        }

        // 7. Score components (total 0...100)
        let durationPts = scoreDuration(totalSleepMinutes: totalSleepMin)
        let efficiencyPts = scoreEfficiency(efficiency: efficiency)
        let deepFrac = totalSleepMin > 0 ? (deepMin / totalSleepMin) : 0.0
        let remFrac = totalSleepMin > 0 ? (remMin / totalSleepMin) : 0.0
        let deepPts = scoreStageFraction(deepFrac, optLow: 0.15, optHigh: 0.25, maxPoints: 15)
        let remPts = scoreStageFraction(remFrac, optLow: 0.20, optHigh: 0.25, maxPoints: 15)
        let recoveryPts = scoreRecovery(restingHR: restingHR, avgRMSSD: avgRMSSD, userAge: userAge)
        let sleepPeriodMin = totalSleepMin + wasoMin
        let wasoFrac = sleepPeriodMin > 0 ? (wasoMin / sleepPeriodMin) : 1.0
        let restlessnessPts = scoreRestlessness(wasoFraction: wasoFrac, awakenings: awakenings, hasSleep: totalSleepMin > 0)

        let components = [
            ScoreComponent(name: "Schlafdauer", points: durationPts, maxPoints: 30),
            ScoreComponent(name: "Effizienz", points: efficiencyPts, maxPoints: 20),
            ScoreComponent(name: "Tiefschlaf", points: deepPts, maxPoints: 15),
            ScoreComponent(name: "REM", points: remPts, maxPoints: 15),
            ScoreComponent(name: "Erholung", points: recoveryPts, maxPoints: 10),
            ScoreComponent(name: "Unruhe", points: restlessnessPts, maxPoints: 10)
        ]
        let totalScore = min(100, max(0, components.reduce(0) { $0 + $1.points }))

        return SleepAnalysisResult(
            sleepOnset: sleepOnset,
            wakeTime: wakeTime,
            totalSleepMinutes: totalSleepMin,
            sleepEfficiency: efficiency,
            stages: stages,
            awakeMinutes: awakeMin,
            lightMinutes: lightMin,
            deepMinutes: deepMin,
            remMinutes: remMin,
            restingHR: restingHR,
            avgRMSSD: avgRMSSD,
            avgRespirationRate: avgResp,
            vesCount: totalVES,
            svesCount: totalSVES,
            score: totalScore,
            scoreComponents: components
        )
    }

    // MARK: - Scoring helpers

    private static func scoreDuration(totalSleepMinutes: Double) -> Int {
        guard totalSleepMinutes > 0 else { return 0 }
        if totalSleepMinutes >= 420.0 && totalSleepMinutes <= 540.0 {
            return 30
        } else if totalSleepMinutes < 420.0 {
            let ratio = max(0.0, (totalSleepMinutes - 120.0) / 300.0)
            return Int(round(ratio * 30.0))
        } else {
            let ratio = max(0.0, 1.0 - (totalSleepMinutes - 540.0) / 240.0)
            return Int(round(ratio * 30.0))
        }
    }

    private static func scoreEfficiency(efficiency: Double) -> Int {
        guard efficiency > 0 else { return 0 }
        if efficiency >= 0.90 { return 20 }
        let ratio = max(0.0, (efficiency - 0.50) / 0.40)
        return Int(round(ratio * 20.0))
    }

    private static func scoreStageFraction(_ frac: Double, optLow: Double, optHigh: Double, maxPoints: Int) -> Int {
        guard frac > 0 else { return 0 }
        if frac >= optLow && frac <= optHigh {
            return maxPoints
        } else if frac < optLow {
            let ratio = max(0.0, frac / optLow)
            return Int(round(ratio * Double(maxPoints)))
        } else {
            let ratio = max(0.0, 1.0 - (frac - optHigh) / 0.35)
            return Int(round(ratio * Double(maxPoints)))
        }
    }

    /// Age-stratified recovery score (0...10) combining resting HR and Voss et al. 2015 RMSSD norms.
    private static func scoreRecovery(restingHR: Double?, avgRMSSD: Double?, userAge: Int) -> Int {
        if restingHR == nil && avgRMSSD == nil { return 5 }
        var scoreSum = 0.0
        var weightSum = 0.0
        if let rhr = restingHR {
            let hrNorm = min(1.0, max(0.0, (82.0 - rhr) / 32.0))
            scoreSum += hrNorm
            weightSum += 1.0
        }
        if let rmssd = avgRMSSD {
            let ageNorm = expectedRMSSDMean(forAge: userAge)
            let low = ageNorm * 0.40
            let high = ageNorm * 1.55
            let hrvNorm = min(1.0, max(0.0, (rmssd - low) / max(10.0, high - low)))
            scoreSum += hrvNorm
            weightSum += 1.0
        }
        return Int(round((scoreSum / weightSum) * 10.0))
    }

    private static func expectedRMSSDMean(forAge age: Int) -> Double {
        if age < 25 { return 48.0 }
        if age < 35 { return 41.0 }
        if age < 45 { return 34.0 }
        if age < 55 { return 25.0 }
        if age < 65 { return 21.0 }
        return 19.0
    }

    private static func scoreRestlessness(wasoFraction: Double, awakenings: Int, hasSleep: Bool) -> Int {
        guard hasSleep else { return 0 }
        let wasoScore = max(0.0, 1.0 - wasoFraction / 0.25)
        let awakePenalty = min(0.5, Double(max(0, awakenings - 2)) * 0.08)
        let combined = max(0.0, wasoScore - awakePenalty)
        return Int(round(combined * 10.0))
    }

    // MARK: - Math / Window helpers

    private static func percentile(_ sorted: [Double], p: Double) -> Double? {
        guard !sorted.isEmpty else { return nil }
        if sorted.count == 1 { return sorted[0] }
        let clamped = min(1.0, max(0.0, p))
        let idx = clamped * Double(sorted.count - 1)
        let low = Int(floor(idx))
        let high = min(sorted.count - 1, low + 1)
        let frac = idx - Double(low)
        return sorted[low] * (1.0 - frac) + sorted[high] * frac
    }

    private static func localStdDev(
        epochs: [EpochSummary],
        center: Int,
        radius: Int,
        extract: (EpochSummary) -> Double?
    ) -> Double? {
        let low = max(0, center - radius)
        let high = min(epochs.count - 1, center + radius)
        var vals: [Double] = []
        vals.reserveCapacity(high - low + 1)
        for i in low...high {
            if let v = extract(epochs[i]) {
                vals.append(v)
            }
        }
        return stdDev(vals)
    }

    private static func localStdDevValues(_ values: [Double?], center: Int, radius: Int) -> Double? {
        let low = max(0, center - radius)
        let high = min(values.count - 1, center + radius)
        var vals: [Double] = []
        vals.reserveCapacity(high - low + 1)
        for i in low...high {
            if let v = values[i] {
                vals.append(v)
            }
        }
        return stdDev(vals)
    }

    private static func stdDev(_ vals: [Double]) -> Double? {
        guard vals.count >= 2 else { return nil }
        let mean = vals.reduce(0.0, +) / Double(vals.count)
        var sumSq = 0.0
        for v in vals {
            let d = v - mean
            sumSq += d * d
        }
        return (sumSq / Double(vals.count - 1)).squareRoot()
    }

    private static func findFirstSleepRun(isAwake: [Bool], minRun: Int) -> Int? {
        var run = 0
        for i in 0..<isAwake.count {
            if !isAwake[i] {
                run += 1
                if run >= minRun {
                    return i - minRun + 1
                }
            } else {
                run = 0
            }
        }
        return nil
    }

    private static func findLastSleepRun(isAwake: [Bool], minRun: Int) -> Int? {
        var run = 0
        for i in stride(from: isAwake.count - 1, through: 0, by: -1) {
            if !isAwake[i] {
                run += 1
                if run >= minRun {
                    return i + minRun - 1
                }
            } else {
                run = 0
            }
        }
        return nil
    }
}
