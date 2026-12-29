import Foundation

/// Overnight sleep staging and sleep-score calculation from 30-second `EpochSummary` sequences
/// and optional raw beat-to-beat RR intervals (`RawSleepRR`).
///
/// Frozen v2 methodology:
/// - Pair-masked RMSSD & batch zero-phase (`filtfilt`) RSA respiration when raw RR is supplied
/// - 10-min sliding-window `sleepOnset` / `wakeTime` (>= 80% sleep, exact first/last sleep epoch)
/// - Symmetric shrinking sleep-HR median in the first night third (neutralized only in first 15 min or < 15 epochs)
/// - 4-state Viterbi HMM + strict deterministic Two-Pass post-smoothing (preserves micro-arousals & forbids deep<->rem)
/// - Count-based causal historical baseline (up to 30 valid nights within 90 days) with MAD Z-scores & score-blending
public enum SleepAnalyzer {
    /// Epochs sorted by time, may contain gaps. Returns stages aligned 1:1 with `epochs`.
    public static func analyze(
        epochs: [EpochSummary],
        rawRR: [RawSleepRR] = [],
        userAge: Int = 35,
        history: [HistoricalNightMetrics] = []
    ) -> SleepAnalysisResult {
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

        // 0. Ensure chronological order (map stages back to original order if input was unsorted)
        let isSorted = zip(epochs, epochs.dropFirst()).allSatisfy { $0.start <= $1.start }
        let indexed: [(origIdx: Int, ep: EpochSummary)] = isSorted
            ? epochs.enumerated().map { ($0.offset, $0.element) }
            : epochs.enumerated().map { ($0.offset, $0.element) }.sorted { $0.ep.start < $1.ep.start }
        let sortedInput = indexed.map(\.ep)

        // If raw RR is available, recompute pair-masked HR/RMSSD and batch zero-phase filtfilt RSA
        let workingEpochs = rawRR.isEmpty ? sortedInput : enrichEpochs(sortedInput, rawRR: rawRR)

        let n = workingEpochs.count
        let epochDur = percentile(workingEpochs.map { max(1.0, $0.duration) }.sorted(), p: 0.50) ?? 30.0

        // 1. Night baselines & RMSSD outlier sanitization (discard > cap, never clamp)
        let cleanHRs = workingEpochs.compactMap { ep -> Double? in
            guard ep.artifactFraction <= 0.5, let hr = ep.meanHR, hr.isFinite, hr > 20.0, hr < 250.0 else { return nil }
            return hr
        }.sorted()
        let allHRs = cleanHRs.isEmpty
            ? workingEpochs.compactMap { ep -> Double? in
                guard let hr = ep.meanHR, hr.isFinite, hr > 20.0, hr < 250.0 else { return nil }
                return hr
            }.sorted()
            : cleanHRs
        let restingHR = percentile(allHRs, p: 0.10)
        let medianHR = percentile(allHRs, p: 0.50)

        let rawCleanRMSSDs = workingEpochs.compactMap { ep -> Double? in
            guard ep.artifactFraction <= 0.5, let r = ep.rmssd, r.isFinite, r > 0.0, r <= 180.0 else { return nil }
            return r
        }.sorted()
        let fallbackRMSSDs = workingEpochs.compactMap { ep -> Double? in
            guard let r = ep.rmssd, r.isFinite, r > 0.0, r <= 180.0 else { return nil }
            return r
        }.sorted()
        let baseRMSSDs = rawCleanRMSSDs.isEmpty ? fallbackRMSSDs : rawCleanRMSSDs
        let medianRMSSD = percentile(baseRMSSDs, p: 0.50)
        let rmssdCap = min(180.0, max(95.0, (medianRMSSD ?? 40.0) * 2.8))

        let cleanRMSSDPerEpoch: [Double?] = workingEpochs.map { ep in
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
                if let act = workingEpochs[idx].activity {
                    weightedAct += w * act
                    weightSum += w
                    hasActInWindow = true
                }
            }
            let smoothedAct = (hasActInWindow && weightSum > 0) ? (weightedAct / weightSum) : nil
            let rawAct = workingEpochs[i].activity
            let hr = workingEpochs[i].meanHR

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

        // 3. Sliding-window sleepOnset and wakeTime (10 min window with >= 80% sleep; exact first/last sleep epoch)
        let winSize = max(3, Int(round(600.0 / max(1.0, epochDur))))
        let minSleepInWin = Int(ceil(0.80 * Double(winSize)))

        let firstSleepIdx: Int?
        let lastSleepIdx: Int?
        if n >= winSize {
            firstSleepIdx = findFirstSleepWindow(isAwake: isAwake, windowSize: winSize, minSleepCount: minSleepInWin)
                ?? findFirstSleepRun(isAwake: isAwake, minRun: 3)
                ?? isAwake.firstIndex(of: false)
            lastSleepIdx = findLastSleepWindow(isAwake: isAwake, windowSize: winSize, minSleepCount: minSleepInWin)
                ?? findLastSleepRun(isAwake: isAwake, minRun: 3)
                ?? isAwake.lastIndex(of: false)
        } else {
            firstSleepIdx = findFirstSleepRun(isAwake: isAwake, minRun: 3) ?? isAwake.firstIndex(of: false)
            lastSleepIdx = findLastSleepRun(isAwake: isAwake, minRun: 3) ?? isAwake.lastIndex(of: false)
        }

        let sleepOnset: Timestamp?
        let wakeTime: Timestamp?
        if let f = firstSleepIdx, let l = lastSleepIdx, f <= l {
            sleepOnset = workingEpochs[f].start
            wakeTime = workingEpochs[l].start + workingEpochs[l].duration
            for i in 0..<f { isAwake[i] = true }
            if l + 1 < n {
                for i in (l + 1)..<n { isAwake[i] = true }
            }
        } else {
            sleepOnset = nil
            wakeTime = nil
        }

        let effectiveOnset = sleepOnset ?? workingEpochs.first?.start ?? 0.0
        let effectiveWake = wakeTime ?? workingEpochs.last.map { $0.start + $0.duration } ?? effectiveOnset
        let sleepPeriodSec = max(1800.0, effectiveWake - effectiveOnset)

        // 3b. Walch et al. (2019) within-night relative baselines (robust median + MAD over sleep epochs)
        let sleepIndices = (0..<n).filter { !isAwake[$0] }
        let sleepHRVals = sleepIndices.compactMap { workingEpochs[$0].meanHR }.filter { $0.isFinite }
        let (sleepHRMedOpt, sleepHRMADOpt) = medianAndMAD(sleepHRVals) ?? (nil, nil)
        let sleepHRMed = sleepHRMedOpt ?? medianHR ?? 60.0
        let sleepHRSigma = max(2.2, 1.4826 * (sleepHRMADOpt ?? 2.0))

        let sleepLnRMSSDs = sleepIndices.compactMap { cleanRMSSDPerEpoch[$0] }.filter { $0 > 1.0 }.map { log($0) }
        let (sleepLnRMedOpt, sleepLnRMADOpt) = medianAndMAD(sleepLnRMSSDs) ?? (nil, nil)
        let sleepLnRMed = sleepLnRMedOpt ?? log(max(10.0, medianRMSSD ?? 35.0))
        let sleepLnRSigma = max(0.14, 1.4826 * (sleepLnRMADOpt ?? 0.12))

        // Chest-strap adaptive motion floor (accounts for breathing/mattress vibration at 8-15 mg)
        let sleepActs = sleepIndices.compactMap { workingEpochs[$0].activity }.filter { $0.isFinite && $0 >= 0 }.sorted()
        let actBaseline = min(14.0, percentile(sleepActs, p: 0.25) ?? 3.0)

        // Precompute local variability series for within-night Z-normalization (Fonseca/Walch)
        let hrStdSeries: [Double?] = (0..<n).map { localStdDev(epochs: workingEpochs, center: $0, radius: 3) { $0.meanHR } }
        let rmssdStdSeries: [Double?] = (0..<n).map { localStdDevValues(cleanRMSSDPerEpoch, center: $0, radius: 3) }
        let respStdSeries: [Double?] = (0..<n).map { localStdDev(epochs: workingEpochs, center: $0, radius: 3) { $0.respirationRate } }

        let sleepHRStdVals = sleepIndices.compactMap { hrStdSeries[$0] }.filter { $0.isFinite }
        let (hrStdMedOpt, hrStdMADOpt) = medianAndMAD(sleepHRStdVals) ?? (nil, nil)
        let hrStdMed = hrStdMedOpt ?? 1.6
        let hrStdSigma = max(0.55, 1.4826 * (hrStdMADOpt ?? 0.6))

        let sleepRespStdVals = sleepIndices.compactMap { respStdSeries[$0] }.filter { $0.isFinite }
        let (respStdMedOpt, respStdMADOpt) = medianAndMAD(sleepRespStdVals) ?? (nil, nil)
        let respStdMed = respStdMedOpt ?? 1.0
        let respStdSigma = max(0.35, 1.4826 * (respStdMADOpt ?? 0.35))

        // Within-night robust Median/MAD normalization for RMSSD variability (symmetric with HR & resp)
        let sleepRMSSDStdVals = sleepIndices.compactMap { rmssdStdSeries[$0] }.filter { $0.isFinite }
        let (rmssdStdMedOpt, rmssdStdMADOpt) = medianAndMAD(sleepRMSSDStdVals) ?? (nil, nil)
        let rmssdStdMed = rmssdStdMedOpt ?? max(4.0, (medianRMSSD ?? 35.0) * 0.22)
        let rmssdStdSigma = max(2.0, 1.4826 * (rmssdStdMADOpt ?? max(2.0, rmssdStdMed * 0.45)))

        // Non-linear HRV Poincaré SD1/SD2 complexity ratio per epoch (when rawRR is supplied)
        let poincareRatios: [Double?] = rawRR.isEmpty
            ? Array(repeating: nil, count: n)
            : computePoincareSD1OverSD2(epochs: workingEpochs, rawRR: rawRR)

        // 4. Compute emission log-likelihoods for 4 states: [0: awake, 1: light, 2: deep, 3: rem]
        // Hybrid weighting: ~80% scientific methods (Walch Z-scores + Fonseca/CReSS CRSS + Poincaré SD1/SD2),
        // ~20% Polar H10 chest-strap adaptations (breathing-motion floor, slow-HR-drop fairness, backup penalty).
        var emissions = Array(repeating: Array(repeating: -10.0, count: 4), count: n)

        for i in 0..<n {
            let ep = workingEpochs[i]
            let rawAct = ep.activity

            if isAwake[i] {
                let strongMove = (rawAct ?? 0) > 40.0
                emissions[i][0] = strongMove ? 4.5 : 2.5
                emissions[i][1] = -2.0
                emissions[i][2] = -6.0
                emissions[i][3] = -5.0
                continue
            }

            let hrStd = hrStdSeries[i]
            let rmssdStd = rmssdStdSeries[i]
            let respStd = respStdSeries[i]

            // Relative chest-strap stillness (20% H10 adaptation: don't punish mild breathing vibration)
            let hasACC = (rawAct != nil)
            let relAct = rawAct.map { max(0.0, $0 - actBaseline) }
            let veryStill = hasACC ? ((relAct ?? 0) < 7.0 && (rawAct ?? 0) < 22.0) : ((hrStd ?? 2.0) < 1.8)
            let still = hasACC ? ((relAct ?? 0) < 14.0 && (rawAct ?? 0) < 32.0) : ((hrStd ?? 2.5) < 3.5)

            let sinceOnset = max(0.0, ep.start - effectiveOnset)
            let untilWake = max(0.0, effectiveWake - ep.start)
            let progress = min(1.0, max(0.0, sinceOnset / sleepPeriodSec))

            // Walch et al. (2019) circadian / Process-S proxy
            let deepCircadianBias: Double
            if progress < 0.38 {
                deepCircadianBias = 0.65
            } else if progress < 0.58 {
                deepCircadianBias = -0.85
            } else {
                deepCircadianBias = -3.2
            }

            // Soft circadian prior (allows genuine strong early REM instead of hard prohibition)
            let remCircadianBias: Double
            if sinceOnset < 2700.0 {
                remCircadianBias = -2.8
            } else if progress < 0.40 {
                remCircadianBias = -0.3
            } else if progress < 0.70 {
                remCircadianBias = 0.9
            } else {
                remCircadianBias = 1.7
            }

            // Symmetric shrinking local sleep-HR median [t - k, t + k] for first-third slow-HR-drop fairness
            let halfWindowSec = min(sinceOnset, untilWake, 3000.0)
            let localSleepHR = symmetricLocalSleepHRMedian(
                epochs: workingEpochs,
                isAwake: isAwake,
                centerIndex: i,
                centerTime: ep.start,
                halfWindowSec: halfWindowSec
            )
            let neutralizeHRPenalty = (sinceOnset < 900.0) || (localSleepHR.count < 15)

            // --- DEEP SLEEP (N3) EVIDENCE ---
            var deepScore = deepCircadianBias
            if veryStill {
                deepScore += 0.85
            } else if still {
                deepScore += 0.25
            } else {
                deepScore -= 2.6
            }

            // (A) Within-night relative HR Z-score (Walch) + slow-HR-drop local median in first third
            if let hr = ep.meanHR, let rest = restingHR {
                let zHR = (hr - sleepHRMed) / sleepHRSigma
                if progress < 0.38 {
                    let refMed = localSleepHR.median ?? sleepHRMed
                    // Combine night-relative Z-score with absolute proximity to nadir;
                    // keep completely average HR/HRV flat plateaus classified as light sleep.
                    if hr <= rest + 2.8 || zHR <= -0.65 {
                        deepScore += 1.65
                    } else if hr <= refMed - 1.0 || zHR <= -0.35 {
                        deepScore += 0.95
                    } else if hr >= refMed - 0.2 && !neutralizeHRPenalty {
                        deepScore -= 0.65
                    }
                } else {
                    if hr <= rest + 2.5 {
                        deepScore += 1.45
                    } else if hr <= sleepHRMed - 1.5 {
                        deepScore += 0.80
                    } else if hr >= sleepHRMed - 0.5 {
                        deepScore -= 1.4
                    }
                }
            }

            // (B) Relative HR stability Z-score (low variance -> parasympathetic N3)
            if let hStd = hrStd {
                let zHStd = (hStd - hrStdMed) / hrStdSigma
                if zHStd <= -0.25 || hStd < 1.6 {
                    deepScore += 0.85
                } else if zHStd >= 1.2 || hStd > 3.2 {
                    deepScore -= 1.35
                }
            }

            // (C) Relative log-RMSSD Z-score & within-night Z-normalized stability
            if let r = cleanRMSSDPerEpoch[i], r > 1.0, let medR = medianRMSSD {
                let zLnR = (log(r) - sleepLnRMed) / sleepLnRSigma
                let zRStd = rmssdStd.map { ($0 - rmssdStdMed) / rmssdStdSigma } ?? 0.0
                let rStable = zRStd <= 0.65 || (rmssdStd ?? 0) < max(9.5, medR * 0.36)
                if (zLnR >= 0.35 || r >= medR * 1.08) && rStable {
                    deepScore += (progress < 0.38 ? 1.45 : 1.30)
                } else if (zLnR >= -0.15 || r >= medR * 0.90) && rStable {
                    deepScore += 0.55
                } else if !rStable {
                    deepScore -= (progress < 0.38 ? 0.75 : 1.40)
                }
            }

            // (D) Cardiorespiratory coupling: respiratory regularity Z-score (Fonseca / CReSS)
            if let rStd = respStd {
                let zRStd = (rStd - respStdMed) / respStdSigma
                if zRStd <= -0.25 || rStd < 1.0 {
                    deepScore += 0.80
                } else if zRStd >= 1.1 || rStd > 1.8 {
                    deepScore -= 1.15
                }
            }

            // (E) Non-linear HRV: Poincaré SD1/SD2 (high SD1/SD2 = dominant RSA, low sympathetic drift -> N3)
            if let sdRatio = poincareRatios[i] {
                if sdRatio >= 0.55 {
                    deepScore += 0.65
                } else if sdRatio < 0.25 {
                    deepScore -= 0.55
                }
            }

            if ep.source == .backupRR {
                deepScore -= 0.45
            }

            // --- REM SLEEP EVIDENCE ---
            var remScore = remCircadianBias
            if !still { remScore -= 2.4 }
            if let hStd = hrStd {
                let zHStd = (hStd - hrStdMed) / hrStdSigma
                if hStd >= 2.0 || zHStd >= 0.75 { remScore += 1.95 }
                else if hStd >= 1.3 || zHStd >= 0.25 { remScore += 1.15 }
                else if hStd < 0.9 && zHStd < -0.5 { remScore -= 1.15 }
            }
            if let rStd = rmssdStd {
                let zRStd = (rStd - rmssdStdMed) / rmssdStdSigma
                if zRStd >= 0.55 { remScore += 1.45 }
                else if zRStd >= 0.15 { remScore += 0.75 }
            }
            if let hr = ep.meanHR {
                if hr >= sleepHRMed + 0.8 { remScore += 0.75 }
                else if let rest = restingHR, hr <= rest + 1.0 { remScore -= 1.2 }
            }
            if let respS = respStd {
                let zRStd = (respS - respStdMed) / respStdSigma
                if respS >= 1.2 || zRStd >= 0.65 { remScore += 1.2 }
            }
            if let sdRatio = poincareRatios[i], sdRatio < 0.28 {
                // Sympathetic slow surges elevate SD2 relative to SD1 -> typical of REM
                remScore += 0.55
            }

            // Artifact penalty: noisy epochs shrink extreme deep/rem log-likelihoods toward neutral light sleep
            if ep.artifactFraction > 0.35 {
                let noiseWeight = min(1.0, (ep.artifactFraction - 0.35) / 0.55)
                deepScore -= 2.2 * noiseWeight
                remScore -= 1.6 * noiseWeight
            }

            let lightScore = 2.15 + (still ? 0.45 : -0.2)

            emissions[i][0] = -4.0
            emissions[i][1] = lightScore
            emissions[i][2] = deepScore
            emissions[i][3] = remScore
        }

        // 5. Viterbi decoding over 4 states (balanced transitions so real 3+ min N3 bouts survive)
        // States: 0=awake, 1=light, 2=deep, 3=rem
        let trans: [[Double]] = [
            // to: awake, light, deep,  rem
            [ 0.0,  -1.8, -6.0, -6.0], // from awake
            [-2.2,   0.0, -1.35, -2.0], // from light
            [-5.0,  -1.35, 0.0, -7.5], // from deep
            [-4.5,  -1.8, -7.5,  0.0]  // from rem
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
                stages[f + t] = isAwake[f + t] ? .awake : st
            }
        } else {
            stages = Array(repeating: .awake, count: n)
        }

        // Strict deterministic Two-Pass post-smoothing (preserves micro-arousals & forbids deep<->rem)
        stages = postSmoothStages(stages, epochSeconds: epochDur)

        // 5b. Calibrated per-epoch posterior confidence via numerically stable softmax over emissions,
        //     damped by epoch artifact fraction (transparent certainty for every 30-s epoch).
        let stateMapForConf: [SleepStage] = [.awake, .light, .deep, .rem]
        var confidences = Array(repeating: 0.5, count: n)
        for i in 0..<n {
            let logits = emissions[i]
            let maxLogit = logits.max() ?? 0.0
            let exps = logits.map { exp(max(-30.0, $0 - maxLogit)) }
            let sumExp = max(1e-9, exps.reduce(0.0, +))
            let chosenIdx = stateMapForConf.firstIndex(of: stages[i]) ?? 1
            let rawProb = exps[chosenIdx] / sumExp
            let artFactor = max(0.15, 1.0 - max(0.0, min(1.0, workingEpochs[i].artifactFraction)) * 0.85)
            confidences[i] = max(0.05, min(0.99, rawProb * artFactor))
        }
        let overallConf: Double? = confidences.isEmpty
            ? nil
            : (confidences.reduce(0.0, +) / Double(confidences.count))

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
            let durMin = max(0.0, workingEpochs[i].duration) / 60.0
            totalVES += workingEpochs[i].vesCount
            totalSVES += workingEpochs[i].svesCount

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
                if let resp = workingEpochs[i].respirationRate { sleepResps.append(resp) }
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
            let allResps = workingEpochs.compactMap { $0.respirationRate }
            avgResp = !allResps.isEmpty ? (allResps.reduce(0.0, +) / Double(allResps.count)) : nil
        }

        // 7. Score components (total 0...100)
        let durationPts = scoreDuration(totalSleepMinutes: totalSleepMin)
        let efficiencyPts = scoreEfficiency(efficiency: efficiency)
        let deepFrac = totalSleepMin > 0 ? (deepMin / totalSleepMin) : 0.0
        let remFrac = totalSleepMin > 0 ? (remMin / totalSleepMin) : 0.0
        let deepPts = scoreStageFraction(deepFrac, optLow: 0.15, optHigh: 0.25, maxPoints: 15)
        let remPts = scoreStageFraction(remFrac, optLow: 0.20, optHigh: 0.25, maxPoints: 15)
        let recoveryPts = scoreRecovery(
            restingHR: restingHR,
            avgRMSSD: avgRMSSD,
            userAge: userAge,
            currentDate: workingEpochs[0].start,
            history: history
        )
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

        // Re-map stages & confidences back to caller's original epoch order if caller passed unsorted epochs
        let finalStages: [SleepStage]
        let finalConfidences: [Double]
        if isSorted {
            finalStages = stages
            finalConfidences = confidences
        } else {
            var remapped = Array(repeating: SleepStage.light, count: n)
            var remappedConf = Array(repeating: 0.5, count: n)
            for (sortedPos, item) in indexed.enumerated() {
                remapped[item.origIdx] = stages[sortedPos]
                remappedConf[item.origIdx] = confidences[sortedPos]
            }
            finalStages = remapped
            finalConfidences = remappedConf
        }

        return SleepAnalysisResult(
            sleepOnset: sleepOnset,
            wakeTime: wakeTime,
            totalSleepMinutes: totalSleepMin,
            sleepEfficiency: efficiency,
            stages: finalStages,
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
            scoreComponents: components,
            stageConfidences: finalConfidences,
            overallConfidence: overallConf
        )
    }

    // MARK: - Raw-RR Epoch Enrichment (Pair-Masked RMSSD + Batch filtfilt RSA)

    /// Recomputes per-epoch HR, pair-masked RMSSD, and missing respiration rates (via zero-phase `filtfilt` RSA)
    /// directly from unfiltered raw beat-to-beat RR intervals. Safe to re-run during `Neu analysieren`.
    public static func enrichEpochs(_ epochs: [EpochSummary], rawRR: [RawSleepRR]) -> [EpochSummary] {
        guard !epochs.isEmpty, !rawRR.isEmpty else { return epochs }
        var out = epochs
        let sortedRaw = rawRR.filter { $0.t.isFinite }.sorted { $0.t < $1.t }
        guard !sortedRaw.isEmpty else { return epochs }

        // Sort epoch indices chronologically so unsorted inputs & slightly overlapping merged
        // stream/backup epochs never skip raw RR samples; write enriched values back to original slots.
        let order = epochs.indices.sorted { epochs[$0].start < epochs[$1].start }
        var rrIdx = 0
        let rrCount = sortedRaw.count

        for pos in 0..<order.count {
            let origIdx = order[pos]
            let start = out[origIdx].start
            let end = start + max(1.0, out[origIdx].duration)
            while rrIdx < rrCount && sortedRaw[rrIdx].t < start {
                rrIdx += 1
            }
            var bucket: [Double] = []
            var scan = rrIdx
            while scan < rrCount && sortedRaw[scan].t < end {
                bucket.append(sortedRaw[scan].ms)
                scan += 1
            }
            // Do not advance rrIdx past the next epoch's start when adjacent merged epochs overlap slightly
            if pos + 1 < order.count {
                let nextStart = out[order[pos + 1]].start
                if nextStart < end {
                    while rrIdx < scan && sortedRaw[rrIdx].t < nextStart {
                        rrIdx += 1
                    }
                } else {
                    rrIdx = scan
                }
            } else {
                rrIdx = scan
            }

            if bucket.count >= 2 {
                let valid = RRFiltering.validityFlags(for: bucket)
                let stats = RRFiltering.hrStats(rrs: bucket, valid: valid)
                if let mHR = stats.meanHR { out[origIdx].meanHR = mHR }
                if let minH = stats.minHR { out[origIdx].minHR = minH }
                let computedRMSSD = RRFiltering.pairMaskedRMSSD(
                    rrs: bucket,
                    valid: valid,
                    epochSeconds: out[origIdx].duration
                )
                // Only overwrite an existing stream RMSSD with nil when rawRR actually had full
                // beat coverage (>= 10 samples) for this epoch (avoids wiping RMSSD after rawRR cap).
                if computedRMSSD != nil || bucket.count >= 10 {
                    out[origIdx].rmssd = computedRMSSD
                }
                var invalidCount = 0
                for v in valid where !v { invalidCount += 1 }
                let frac = Double(invalidCount) / Double(bucket.count)
                out[origIdx].artifactFraction = max(out[origIdx].artifactFraction, frac)
            }
        }

        let batchResps = RSARespirationEstimator.estimatePerEpoch(rawRR: sortedRaw, epochs: out, onlyMissing: true)
        for i in 0..<out.count where out[i].respirationRate == nil {
            out[i].respirationRate = batchResps[i]
        }
        return out
    }

    // MARK: - Strict Deterministic Two-Pass Post-Smoothing

    /// Pass 1: Convert `deep` / `rem` blocks shorter than 3 min (`< 6` epochs at 30 s) to `.light`,
    /// measuring block length across short `.awake` micro-arousals (`<= 1 min`) without modifying `.awake`.
    /// Pass 2: Close short `.light` bridges (`<= 1 min`) ONLY when both immediately adjacent stages are
    /// identical (`.deep` or `.rem`). Preserves `deep -> light (1m) -> rem` and forbids direct `deep <-> rem`.
    public static func postSmoothStages(_ stages: [SleepStage], epochSeconds: Double = 30.0) -> [SleepStage] {
        let n = stages.count
        guard n >= 3 else { return stages }

        let minBlockEpochs = max(2, Int(round(180.0 / max(1.0, epochSeconds))))
        let maxAwakeBridge = max(1, Int(round(60.0 / max(1.0, epochSeconds))))
        let maxLightBridge = max(1, Int(round(60.0 / max(1.0, epochSeconds))))

        var out = stages

        // Pass 1: Short deep/rem blocks (< 3 min) -> light, bridging across <= 1 min awake
        var idx = 0
        while idx < n {
            let st = out[idx]
            guard st == .deep || st == .rem else {
                idx += 1
                continue
            }

            var targetIndices: [Int] = []
            var cursor = idx
            while cursor < n {
                if out[cursor] == st {
                    targetIndices.append(cursor)
                    cursor += 1
                } else if out[cursor] == .awake {
                    var aEnd = cursor
                    while aEnd < n && out[aEnd] == .awake {
                        aEnd += 1
                    }
                    let awakeLen = aEnd - cursor
                    if awakeLen <= maxAwakeBridge && aEnd < n && out[aEnd] == st {
                        cursor = aEnd // bridge over short micro-arousal without touching awake
                    } else {
                        break
                    }
                } else {
                    break
                }
            }

            if targetIndices.count < minBlockEpochs {
                for k in targetIndices {
                    out[k] = .light
                }
            }
            idx = max(idx + 1, cursor)
        }

        // Pass 2: Close short light bridges (<= 1 min) ONLY if flanked by identical deep or rem
        idx = 0
        while idx < n {
            guard out[idx] == .light else {
                idx += 1
                continue
            }
            let runStart = idx
            var runEnd = idx
            while runEnd + 1 < n && out[runEnd + 1] == .light {
                runEnd += 1
            }
            let runLen = runEnd - runStart + 1
            if runLen <= maxLightBridge && runStart > 0 && runEnd + 1 < n {
                let left = out[runStart - 1]
                let right = out[runEnd + 1]
                if left == right && (left == .deep || left == .rem) {
                    for k in runStart...runEnd {
                        out[k] = left
                    }
                }
            }
            idx = runEnd + 1
        }

        return out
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

    /// Count-based causal recovery score (0...10) with score-blending between personal MAD Z-scores
    /// (up to 30 valid nights >= 4 h within 90 days strictly before `currentDate`) and population priors
    /// (Voss et al. 2015 for RMSSD; 50–82 bpm scale for resting HR).
    public static func scoreRecovery(
        restingHR: Double?,
        avgRMSSD: Double?,
        userAge: Int,
        currentDate: Timestamp,
        history: [HistoricalNightMetrics]
    ) -> Int {
        if restingHR == nil && avgRMSSD == nil { return 5 }

        let maxLookbackSec = 90.0 * 86_400.0
        let causalValid = history
            .filter { $0.date < currentDate && (currentDate - $0.date) <= maxLookbackSec && $0.totalSleepMinutes >= 240.0 }
            .sorted { $0.date > $1.date }
            .prefix(30)

        var scoreSum = 0.0
        var weightSum = 0.0

        if let rhr = restingHR, rhr.isFinite {
            let hrPrior = min(1.0, max(0.0, (82.0 - rhr) / 32.0))
            let histRHRs = causalValid.compactMap { $0.restingHR }.filter { $0.isFinite && $0 > 25.0 && $0 < 150.0 }
            let wPers = min(1.0, max(0.0, (Double(histRHRs.count) - 3.0) / 12.0))

            let hrScore: Double
            if wPers > 0.0, let (med, mad) = medianAndMAD(histRHRs) {
                let sigma = max(2.0, 1.4826 * mad) // variance floor >= 2.0 bpm
                let z = (med - rhr) / sigma
                let hrPers = min(1.0, max(0.0, (z + 2.5) / 4.0))
                hrScore = wPers * hrPers + (1.0 - wPers) * hrPrior
            } else {
                hrScore = hrPrior
            }
            scoreSum += hrScore
            weightSum += 1.0
        }

        if let rmssd = avgRMSSD, rmssd.isFinite, rmssd > 0 {
            let ageNorm = expectedRMSSDMean(forAge: userAge)
            let low = ageNorm * 0.40
            let high = ageNorm * 1.55
            let hrvPrior = min(1.0, max(0.0, (rmssd - low) / max(10.0, high - low)))

            let histLnHRV = causalValid
                .compactMap { $0.avgRMSSD }
                .filter { $0.isFinite && $0 > 1.0 && $0 <= 180.0 }
                .map { log($0) }
            let wPers = min(1.0, max(0.0, (Double(histLnHRV.count) - 3.0) / 12.0))

            let hrvScore: Double
            if wPers > 0.0, rmssd > 1.0, let (medLn, madLn) = medianAndMAD(histLnHRV) {
                let sigmaLn = max(0.12, 1.4826 * madLn) // variance floor >= 0.12 on ln(RMSSD)
                let z = (log(rmssd) - medLn) / sigmaLn
                let hrvPers = min(1.0, max(0.0, (z + 2.5) / 4.0))
                hrvScore = wPers * hrvPers + (1.0 - wPers) * hrvPrior
            } else {
                hrvScore = hrvPrior
            }
            scoreSum += hrvScore
            weightSum += 1.0
        }

        guard weightSum > 0 else { return 5 }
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

    private static func medianAndMAD(_ values: [Double]) -> (median: Double, mad: Double)? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        guard let med = percentile(sorted, p: 0.50) else { return nil }
        let absDevs = sorted.map { abs($0 - med) }.sorted()
        let mad = percentile(absDevs, p: 0.50) ?? 0.0
        return (med, mad)
    }

    private static func symmetricLocalSleepHRMedian(
        epochs: [EpochSummary],
        isAwake: [Bool],
        centerIndex: Int,
        centerTime: Timestamp,
        halfWindowSec: Double
    ) -> (median: Double?, count: Int) {
        let lowT = centerTime - halfWindowSec
        let highT = centerTime + halfWindowSec
        var vals: [Double] = []

        // Walk left from centerIndex
        var l = centerIndex
        while l >= 0 && epochs[l].start >= lowT {
            if !isAwake[l], let hr = epochs[l].meanHR, hr.isFinite {
                vals.append(hr)
            }
            l -= 1
        }
        // Walk right from centerIndex + 1
        var r = centerIndex + 1
        while r < epochs.count && epochs[r].start <= highT {
            if !isAwake[r], let hr = epochs[r].meanHR, hr.isFinite {
                vals.append(hr)
            }
            r += 1
        }

        vals.sort()
        return (percentile(vals, p: 0.50), vals.count)
    }

    /// Computes per-epoch Poincaré SD1/SD2 ratio over a centered 90-second raw RR window.
    /// High SD1/SD2 (~0.5+) reflects regular respiratory sinus arrhythmia (typical of N3 deep sleep),
    /// while low SD1/SD2 (<0.3) reflects slow sympathetic surges / drift (typical of REM / wakefulness).
    private static func computePoincareSD1OverSD2(
        epochs: [EpochSummary],
        rawRR: [RawSleepRR]
    ) -> [Double?] {
        let sorted = rawRR.filter { $0.t.isFinite && $0.ms.isFinite && $0.ms >= RRFiltering.minPhysiologicalRRMs && $0.ms <= RRFiltering.maxPhysiologicalRRMs }
            .sorted { $0.t < $1.t }
        guard sorted.count >= 25 else { return Array(repeating: nil, count: epochs.count) }

        var results: [Double?] = Array(repeating: nil, count: epochs.count)
        let order = epochs.indices.sorted { epochs[$0].start < epochs[$1].start }
        var left = 0
        var right = 0
        let rrCount = sorted.count

        for eIdx in order {
            let center = epochs[eIdx].start + epochs[eIdx].duration * 0.5
            let winStart = center - 45.0
            let winEnd = center + 45.0
            while left < rrCount && sorted[left].t < winStart { left += 1 }
            if right < left { right = left }
            while right < rrCount && sorted[right].t <= winEnd { right += 1 }

            let count = right - left
            guard count >= 25 else { continue }

            var mean = 0.0
            for k in left..<right { mean += sorted[k].ms }
            mean /= Double(count)

            var varSum = 0.0
            var sdsdSum = 0.0
            var diffCount = 0
            for k in left..<right {
                let d = sorted[k].ms - mean
                varSum += d * d
                if k > left {
                    let gap = sorted[k].t - sorted[k - 1].t
                    if gap <= 3.0 {
                        let diff = sorted[k].ms - sorted[k - 1].ms
                        sdsdSum += diff * diff
                        diffCount += 1
                    }
                }
            }
            guard diffCount >= 20 else { continue }
            let sdnn2 = varSum / Double(count - 1)
            let sdsd2 = sdsdSum / Double(diffCount)
            let sd1Sq = 0.5 * sdsd2
            let sd2Sq = max(1e-6, 2.0 * sdnn2 - sd1Sq)
            let ratio = (sd1Sq / sd2Sq).squareRoot()
            if ratio.isFinite && ratio > 0 && ratio <= 3.0 {
                results[eIdx] = ratio
            }
        }

        return results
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
            if let v = extract(epochs[i]), v.isFinite {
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
            if let v = values[i], v.isFinite {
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

    /// Sliding window from start: first window with >= `minSleepCount` non-awake epochs;
    /// returns the exact index of the FIRST sleep epoch inside that qualifying window.
    private static func findFirstSleepWindow(isAwake: [Bool], windowSize: Int, minSleepCount: Int) -> Int? {
        let n = isAwake.count
        guard n >= windowSize else { return nil }
        var sleepCount = 0
        for i in 0..<windowSize where !isAwake[i] {
            sleepCount += 1
        }
        if sleepCount >= minSleepCount {
            for k in 0..<windowSize where !isAwake[k] { return k }
        }
        if n > windowSize {
            for start in 1...(n - windowSize) {
                if !isAwake[start - 1] { sleepCount -= 1 }
                if !isAwake[start + windowSize - 1] { sleepCount += 1 }
                if sleepCount >= minSleepCount {
                    for k in start..<(start + windowSize) where !isAwake[k] {
                        return k
                    }
                }
            }
        }
        return nil
    }

    /// Sliding window from end: last window with >= `minSleepCount` non-awake epochs;
    /// returns the exact index of the LAST sleep epoch inside that qualifying window.
    private static func findLastSleepWindow(isAwake: [Bool], windowSize: Int, minSleepCount: Int) -> Int? {
        let n = isAwake.count
        guard n >= windowSize else { return nil }
        var sleepCount = 0
        for i in (n - windowSize)..<n where !isAwake[i] {
            sleepCount += 1
        }
        if sleepCount >= minSleepCount {
            for k in stride(from: n - 1, through: n - windowSize, by: -1) where !isAwake[k] {
                return k
            }
        }
        if n > windowSize {
            for end in stride(from: n - 2, through: windowSize - 1, by: -1) {
                let start = end - windowSize + 1
                if !isAwake[end + 1] { sleepCount -= 1 }
                if !isAwake[start] { sleepCount += 1 }
                if sleepCount >= minSleepCount {
                    for k in stride(from: end, through: start, by: -1) where !isAwake[k] {
                        return k
                    }
                }
            }
        }
        return nil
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
