import Foundation

// MARK: - 1. Nocturnal Hammock Recovery Timing („Nächtlicher Hängematten-Erholungszeitpunkt“)

public enum SleepHammockClassification: String, Sendable, Codable, Equatable {
    case optimalHammock
    case earlyRecovery
    case lateDrop
    case flatCurve

    public var displayName: String {
        switch self {
        case .optimalHammock: return "Optimale Hängematte"
        case .earlyRecovery: return "Sehr schnelle Erholung"
        case .lateDrop: return "Später Pulsabfall"
        case .flatCurve: return "Flache Kurve"
        }
    }

    public var explanation: String {
        switch self {
        case .optimalHammock:
            return "Dein Puls erreichte in der ersten Nachthälfte/Nachtmitte sein klares Minimum – typisch für tiefe vegetative Regeneration."
        case .earlyRecovery:
            return "Dein Körper hat sehr schnell nach dem Einschlafen in den tiefen Erholungsmodus geschaltet."
        case .lateDrop:
            return "Dein Puls erreichte sein Minimum erst spät in der Nacht – oft ein Zeichen für spätes Training, späte Mahlzeit oder erhöhte Grundspannung."
        case .flatCurve:
            return "Dein Puls ist über die Nacht kaum abgesunken – Hinweis auf anhaltende Belastung, Stress oder unruhigen Schlaf."
        }
    }
}

public struct SleepHammockAnalysis: Sendable, Codable, Equatable {
    public let minHRTimestamp: Timestamp
    public let hoursAfterOnset: Double
    public let percentOfNight: Double
    public let minSmoothedHR: Double
    public let initialDropBPM: Double
    public let classification: SleepHammockClassification

    public init(
        minHRTimestamp: Timestamp,
        hoursAfterOnset: Double,
        percentOfNight: Double,
        minSmoothedHR: Double,
        initialDropBPM: Double,
        classification: SleepHammockClassification
    ) {
        self.minHRTimestamp = minHRTimestamp
        self.hoursAfterOnset = hoursAfterOnset
        self.percentOfNight = percentOfNight
        self.minSmoothedHR = minSmoothedHR
        self.initialDropBPM = initialDropBPM
        self.classification = classification
    }
}

public enum SleepHammockAnalyzer {
    /// Finds when overnight HR reaches its smoothed minimum (15-min rolling median across sleep epochs)
    /// and classifies the recovery curve ("Hängematte").
    public static func analyze(result: SleepAnalysisResult, epochs: [EpochSummary]) -> SleepHammockAnalysis? {
        guard !epochs.isEmpty, epochs.count == result.stages.count,
              let onset = result.sleepOnset, let wake = result.wakeTime,
              wake - onset >= 1800.0 else {
            return nil
        }

        // Keep valid non-awake sleep epochs with meanHR
        var sleepPts: [(t: Timestamp, hr: Double)] = []
        sleepPts.reserveCapacity(epochs.count)
        for i in 0..<epochs.count {
            let ep = epochs[i]
            guard ep.start >= onset && ep.start <= wake else { continue }
            guard result.stages[i] != .awake else { continue }
            if let hr = ep.meanHR, hr.isFinite, hr > 25.0 && hr < 160.0 {
                sleepPts.append((t: ep.start, hr: hr))
            }
        }
        guard sleepPts.count >= 20 else { return nil }
        sleepPts.sort { $0.t < $1.t }

        // Smooth with ~15-min rolling median (halfWindow = 15 epochs for 30-s epochs)
        let halfWin = min(15, max(3, sleepPts.count / 12))
        var smoothed: [(t: Timestamp, hr: Double)] = []
        smoothed.reserveCapacity(sleepPts.count)

        for i in 0..<sleepPts.count {
            let lo = max(0, i - halfWin)
            let hi = min(sleepPts.count - 1, i + halfWin)
            var slice: [Double] = []
            slice.reserveCapacity(hi - lo + 1)
            for j in lo...hi { slice.append(sleepPts[j].hr) }
            slice.sort()
            smoothed.append((t: sleepPts[i].t, hr: slice[slice.count / 2]))
        }

        // First 30 minutes baseline HR
        let earlyCutoff = onset + 1800.0
        var earlyHRs = sleepPts.filter { $0.t <= earlyCutoff }.map(\.hr)
        if earlyHRs.isEmpty { earlyHRs = Array(sleepPts.prefix(10)).map(\.hr) }
        earlyHRs.sort()
        let earlyMedianHR = earlyHRs[earlyHRs.count / 2]

        guard let minPoint = smoothed.min(by: { $0.hr < $1.hr }) else { return nil }

        let totalDur = max(1.0, wake - onset)
        let hoursAfter = max(0.0, (minPoint.t - onset) / 3600.0)
        let pct = min(1.0, max(0.0, (minPoint.t - onset) / totalDur))
        let drop = earlyMedianHR - minPoint.hr

        let cls: SleepHammockClassification
        if drop < 3.0 {
            cls = .flatCurve
        } else if pct < 0.25 {
            cls = .earlyRecovery
        } else if pct <= 0.62 {
            cls = .optimalHammock
        } else {
            cls = .lateDrop
        }

        return SleepHammockAnalysis(
            minHRTimestamp: minPoint.t,
            hoursAfterOnset: hoursAfter,
            percentOfNight: pct,
            minSmoothedHR: minPoint.hr,
            initialDropBPM: drop,
            classification: cls
        )
    }
}

// MARK: - 2. Training Load Balance (CTL 42d / ATL 7d / TSB Form / ACWR + Sleep-Weighted Recovery)

public enum TrainingLoadStatus: String, Sendable, Equatable {
    case calibrating
    case recovery
    case optimal
    case highLoad
    case overloadRisk

    public var displayName: String {
        switch self {
        case .calibrating: return "Kalibrierung läuft"
        case .recovery: return "Erholung / Unterfordert"
        case .optimal: return "Optimaler Aufbau"
        case .highLoad: return "Hohe Belastung"
        case .overloadRisk: return "Überlastungsrisiko"
        }
    }
}

/// 2D status combining training load (ACWR / modified Banister) with recent sleep & HRV recovery.
public enum RecoveryAdjustedLoadStatus: String, Sendable, Equatable {
    case calibrating
    case ready
    case optimal
    case productiveBuild
    case hiddenFatigue
    case overloadRisk

    public var displayName: String {
        switch self {
        case .calibrating: return "Kalibrierung"
        case .ready: return "Voll erholt"
        case .optimal: return "Optimaler Sweet Spot"
        case .productiveBuild: return "Produktiver Aufbau"
        case .hiddenFatigue: return "Versteckte Ermüdung"
        case .overloadRisk: return "Überlastungs-Risiko"
        }
    }
}

public struct DailyTrainingLoadPoint: Sendable, Equatable, Identifiable {
    public let id: Int
    public let date: Date
    public let dailyTRIMP: Double
    public let ctl: Double
    public let atl: Double
    public let tsb: Double
    public let acwr: Double
    public let recoveryAdjustedATL: Double
    public let recoveryAdjustedACWR: Double
    public let recoveryScore: Double?
}

public struct TrainingLoadSummary: Sendable, Equatable {
    public let timeline: [DailyTrainingLoadPoint]
    public let currentCTL: Double
    public let currentATL: Double
    public let currentTSB: Double
    public let currentACWR: Double
    public let status: TrainingLoadStatus
    public let trimp7Days: Double
    public let trimp28Days: Double

    // Cold-start transparency
    public let trackedDays: Int
    public let isCalibrating: Bool

    // Sleep & HRV-weighted model
    public let currentRecoveryAdjustedATL: Double
    public let currentRecoveryAdjustedACWR: Double
    public let recentRecoveryScore: Double?
    public let recentRecoveryNights: Int
    public let dynamicUpperSweetSpot: Double
    public let recoveryLoadStatus: RecoveryAdjustedLoadStatus
}

public enum TrainingLoadAnalyzer {
    public struct ActivityLoadInput: Sendable {
        public let date: Date
        public let trimp: Double
        public init(date: Date, trimp: Double) {
            self.date = date
            self.trimp = trimp.isFinite ? max(0, trimp) : 0
        }
    }

    public struct NightRecoveryInput: Sendable {
        public let date: Date
        public let sleepScore: Int?
        public let totalSleepMinutes: Double?
        public let rmssd: Double?
        public let restingHR: Double?

        public init(
            date: Date,
            sleepScore: Int? = nil,
            totalSleepMinutes: Double? = nil,
            rmssd: Double? = nil,
            restingHR: Double? = nil
        ) {
            self.date = date
            self.sleepScore = sleepScore
            self.totalSleepMinutes = totalSleepMinutes
            self.rmssd = rmssd
            self.restingHR = restingHR
        }
    }

    /// Computes daily Banister/Coggan CTL (42d Fitness), ATL (7d Fatigue), TSB (Form),
    /// cold-start-protected ACWR, and a sleep/HRV-weighted recovery-adjusted ACWR.
    public static func analyze(
        activities: [ActivityLoadInput],
        nights: [NightRecoveryInput] = [],
        days: Int = 42,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> TrainingLoadSummary {
        let clampedDays = max(14, min(120, days))
        let today = calendar.startOfDay(for: now)
        let warmupDays = 42
        let totalSpan = clampedDays + warmupDays

        var trimpByDay: [Date: Double] = [:]
        var firstActivityDay: Date?
        var totalObservedTRIMP = 0.0
        for act in activities {
            let day = calendar.startOfDay(for: act.date)
            trimpByDay[day, default: 0] += act.trimp
            if act.trimp > 0 {
                totalObservedTRIMP += act.trimp
                if let earliest = firstActivityDay {
                    if day < earliest { firstActivityDay = day }
                } else {
                    firstActivityDay = day
                }
            }
        }

        // How many calendar days have elapsed since the very first recorded activity?
        let trackedDays: Int = {
            guard let first = firstActivityDay else { return 0 }
            let diff = calendar.dateComponents([.day], from: first, to: today).day ?? 0
            return max(1, diff + 1)
        }()
        let isCalibrating = trackedDays < 28

        // Pre-history baseline seed to prevent artificial `ACWR > 2.0` during the first ~6 weeks
        // when the user already trained before starting to track with this app.
        let preHistoryDailySeed: Double = {
            guard let _ = firstActivityDay, trackedDays > 0, trackedDays < 42 else { return 0.0 }
            return totalObservedTRIMP / Double(max(7, trackedDays))
        }()

        // Build personal median baselines for nightly RMSSD & resting HR
        let validRMSSDs = nights.compactMap { n -> Double? in
            guard let v = n.rmssd, v.isFinite, v > 5 else { return nil }
            return v
        }.sorted()
        let medianRMSSD: Double? = validRMSSDs.isEmpty ? nil : validRMSSDs[validRMSSDs.count / 2]

        let validRHRs = nights.compactMap { n -> Double? in
            guard let v = n.restingHR, v.isFinite, v > 30, v < 120 else { return nil }
            return v
        }.sorted()
        let medianRHR: Double? = validRHRs.isEmpty ? nil : validRHRs[validRHRs.count / 2]

        // Map each calendar day to a 0...100 recovery score (attributed to the wake-up / following day)
        var recoveryByDay: [Date: Double] = [:]
        for night in nights {
            let wakeDay = calendar.startOfDay(for: night.date)
            var weightedSum = 0.0
            var weightTotal = 0.0

            if let sc = night.sleepScore {
                let norm = max(0.0, min(100.0, Double(sc)))
                weightedSum += norm * 0.40
                weightTotal += 0.40
            }
            if let mins = night.totalSleepMinutes, mins.isFinite, mins > 60 {
                // 450 min (7.5 h) = 80, 360 min (6 h) = 55, 510 min (8.5 h) = 95
                let norm = max(15.0, min(100.0, 80.0 + (mins - 450.0) * 0.28))
                weightedSum += norm * 0.20
                weightTotal += 0.20
            }
            if let r = night.rmssd, r.isFinite, r > 5, let base = medianRMSSD, base > 5 {
                let rel = (r - base) / base
                let norm = max(10.0, min(100.0, 75.0 + rel * 85.0))
                weightedSum += norm * 0.25
                weightTotal += 0.25
            }
            if let hr = night.restingHR, hr.isFinite, hr > 30, let base = medianRHR, base > 30 {
                let diff = hr - base // higher RHR = worse recovery
                let norm = max(10.0, min(100.0, 75.0 - diff * 5.0))
                weightedSum += norm * 0.15
                weightTotal += 0.15
            }

            if weightTotal > 0.0 {
                let score = weightedSum / weightTotal
                if let existing = recoveryByDay[wakeDay] {
                    recoveryByDay[wakeDay] = (existing + score) * 0.5
                } else {
                    recoveryByDay[wakeDay] = score
                }
            }
        }

        var ctl = preHistoryDailySeed
        var atl = preHistoryDailySeed
        var adjATL = preHistoryDailySeed
        var allPoints: [DailyTrainingLoadPoint] = []
        allPoints.reserveCapacity(totalSpan)

        for offset in stride(from: totalSpan - 1, through: 0, by: -1) {
            guard let rawDay = calendar.date(byAdding: .day, value: -offset, to: today) else { continue }
            // Normalize via startOfDay so DST transitions never cause trimpByDay lookup misses
            let day = calendar.startOfDay(for: rawDay)
            let isBeforeFirstActivity = firstActivityDay.map { day < $0 } ?? false
            let load = isBeforeFirstActivity ? preHistoryDailySeed : (trimpByDay[day] ?? 0.0)

            ctl = ctl + (load - ctl) / 42.0
            atl = atl + (load - atl) / 7.0

            // Sleep/HRV-weighted fatigue decay:
            // Good recovery (score > 75) clears fatigue slightly faster (factor up to 1.25×).
            // Poor recovery (score < 75) slows fatigue clearance (factor down to 0.70×).
            let dayRecScore = recoveryByDay[day]
            let recFactor: Double = {
                guard let s = dayRecScore else { return 1.0 }
                return max(0.70, min(1.25, 1.0 + (s - 75.0) * 0.008))
            }()

            let effectiveDecay = max(0.08, min(0.30, recFactor / 7.0))
            // Keep load intake intact; modulate how quickly existing fatigue decays
            let loadImpact = load / 7.0
            adjATL = max(0.0, adjATL * (1.0 - effectiveDecay) + loadImpact)

            let tsb = ctl - atl
            let acwr = atl / max(8.0, ctl)
            let adjACWR = adjATL / max(8.0, ctl)

            allPoints.append(DailyTrainingLoadPoint(
                id: totalSpan - 1 - offset,
                date: day,
                dailyTRIMP: isBeforeFirstActivity ? 0.0 : load,
                ctl: ctl,
                atl: atl,
                tsb: tsb,
                acwr: acwr,
                recoveryAdjustedATL: adjATL,
                recoveryAdjustedACWR: adjACWR,
                recoveryScore: dayRecScore
            ))
        }

        let visible = Array(allPoints.suffix(clampedDays))
        let last = visible.last
        let curCTL = last?.ctl ?? 0
        let curATL = last?.atl ?? 0
        let curTSB = last?.tsb ?? 0
        let curACWR = last?.acwr ?? 0
        let curAdjATL = last?.recoveryAdjustedATL ?? 0
        let curAdjACWR = last?.recoveryAdjustedACWR ?? 0

        let trimp7 = allPoints.suffix(7).reduce(0.0) { $0 + $1.dailyTRIMP }
        let trimp28 = allPoints.suffix(28).reduce(0.0) { $0 + $1.dailyTRIMP }

        let recentRecScores = allPoints.suffix(7).compactMap(\.recoveryScore)
        let recentRecoveryScore: Double? = recentRecScores.isEmpty
            ? nil
            : (recentRecScores.reduce(0.0, +) / Double(recentRecScores.count))

        // Dynamic upper sweet spot shifts with recent sleep & HRV recovery (1.15 ... 1.40)
        let dynamicUpper: Double = {
            guard let rec = recentRecoveryScore else { return 1.30 }
            return max(1.15, min(1.40, 1.30 + (rec - 75.0) * 0.004))
        }()

        let status: TrainingLoadStatus
        if (curATL < 5.0 && curCTL < 5.0) || isCalibrating {
            status = .calibrating
        } else if curACWR > 1.50 {
            status = .overloadRisk
        } else if curACWR > 1.30 {
            status = .highLoad
        } else if curACWR >= 0.80 {
            status = .optimal
        } else {
            status = .recovery
        }

        let recoveryLoadStatus: RecoveryAdjustedLoadStatus
        if (curATL < 5.0 && curCTL < 5.0) || isCalibrating {
            recoveryLoadStatus = .calibrating
        } else if let rec = recentRecoveryScore {
            let effectiveACWR = curAdjACWR
            if effectiveACWR > 1.50 || (effectiveACWR > dynamicUpper && rec < 60.0) {
                recoveryLoadStatus = .overloadRisk
            } else if effectiveACWR >= 0.80 && rec < 58.0 {
                recoveryLoadStatus = .hiddenFatigue
            } else if effectiveACWR > dynamicUpper && rec >= 72.0 {
                recoveryLoadStatus = .productiveBuild
            } else if effectiveACWR >= 0.80 {
                recoveryLoadStatus = .optimal
            } else {
                recoveryLoadStatus = .ready
            }
        } else {
            if curACWR > 1.50 {
                recoveryLoadStatus = .overloadRisk
            } else if curACWR > 1.30 {
                recoveryLoadStatus = .productiveBuild
            } else if curACWR >= 0.80 {
                recoveryLoadStatus = .optimal
            } else {
                recoveryLoadStatus = .ready
            }
        }

        return TrainingLoadSummary(
            timeline: visible,
            currentCTL: curCTL,
            currentATL: curATL,
            currentTSB: curTSB,
            currentACWR: curACWR,
            status: status,
            trimp7Days: trimp7,
            trimp28Days: trimp28,
            trackedDays: trackedDays,
            isCalibrating: isCalibrating,
            currentRecoveryAdjustedATL: curAdjATL,
            currentRecoveryAdjustedACWR: curAdjACWR,
            recentRecoveryScore: recentRecoveryScore,
            recentRecoveryNights: recentRecScores.count,
            dynamicUpperSweetSpot: dynamicUpper,
            recoveryLoadStatus: recoveryLoadStatus
        )
    }
}

// MARK: - 3. Automatic Aerobic Threshold (LT1 from DFA-α1) & VO2max / Running Economy Trend

public struct VO2TrendPoint: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let date: Date
    public let estimatedVO2max: Double
    public let efficiencyMetersPerBeat: Double
    public let distanceKm: Double
}

public struct ThresholdAndVO2Summary: Sendable, Equatable {
    public let lt1HeartRateBPM: Int?
    public let lt2HeartRateBPM: Int?
    public let lt1SampleCount: Int
    public let lt1ActivityCount: Int
    public let vo2Trend: [VO2TrendPoint]
    public let latestVO2max: Double?
    public let vo2Delta30Days: Double?
    public let latestEfficiencyMetersPerBeat: Double?
}

public enum ThresholdAndVO2Analyzer {
    public struct WorkoutInput: Sendable {
        public let id: UUID
        public let date: Date
        public let activityType: ActivityType
        public let distanceMeters: Double
        public let movingSeconds: Double
        public let avgHR: Double?
        public let samples: [ActivityHRSample]

        public init(
            id: UUID,
            date: Date,
            activityType: ActivityType,
            distanceMeters: Double,
            movingSeconds: Double,
            avgHR: Double?,
            samples: [ActivityHRSample]
        ) {
            self.id = id
            self.date = date
            self.activityType = activityType
            self.distanceMeters = distanceMeters
            self.movingSeconds = movingSeconds
            self.avgHR = avgHR
            self.samples = samples
        }
    }

    public static func analyze(
        workouts: [WorkoutInput],
        maxHR: Double,
        restingHR: Double
    ) -> ThresholdAndVO2Summary {
        let clampedRHR = min(90.0, max(35.0, restingHR))
        let hrReserve = max(40.0, maxHR - clampedRHR)

        // 1. Automatic LT1 (DFA-alpha1 ~ 0.75) & LT2 (~ 0.50) across all activities
        var lt1HRs: [(hr: Double, weight: Double)] = []
        var lt2HRs: [(hr: Double, weight: Double)] = []
        var lt1ActIDs: Set<UUID> = []

        for w in workouts {
            var matchedThisWorkout = false
            for s in w.samples {
                guard let dfa = s.dfaAlpha1, dfa.isFinite, s.hr >= 95 && s.hr <= 245 else { continue }
                let distLT1 = abs(dfa - 0.75)
                if distLT1 <= 0.08 {
                    let weight = max(0.2, 1.0 - (distLT1 / 0.09))
                    lt1HRs.append((hr: Double(s.hr), weight: weight))
                    matchedThisWorkout = true
                }
                let distLT2 = abs(dfa - 0.50)
                if distLT2 <= 0.06 {
                    let weight = max(0.2, 1.0 - (distLT2 / 0.07))
                    lt2HRs.append((hr: Double(s.hr), weight: weight))
                }
            }
            if matchedThisWorkout {
                lt1ActIDs.insert(w.id)
            }
        }

        let lt1BPM: Int? = lt1HRs.count >= 5 ? Int(weightedMedian(lt1HRs).rounded()) : nil
        let rawLT2BPM: Int? = lt2HRs.count >= 5 ? Int(weightedMedian(lt2HRs).rounded()) : nil
        let lt2BPM: Int? = {
            guard let lt2 = rawLT2BPM, maxHR.isFinite, Double(lt2) < maxHR else { return nil }
            if let lt1 = lt1BPM, lt2 <= lt1 { return nil }
            return lt2
        }()

        // 2. VO2max & Running Economy (meters per heartbeat) trend across outdoor GPS runs
        let sortedRuns = workouts
            .filter { $0.activityType == .running && $0.distanceMeters >= 1200.0 && $0.movingSeconds >= 480.0 }
            .sorted { $0.date < $1.date }

        var vo2Points: [VO2TrendPoint] = []
        for run in sortedRuns {
            guard let avgHR = run.avgHR, avgHR.isFinite, avgHR > clampedRHR + 20.0, avgHR <= 250.0 else { continue }
            let speedMPerMin = run.distanceMeters / (run.movingSeconds / 60.0)
            guard speedMPerMin >= 80.0 && speedMPerMin <= 400.0 else { continue } // ~12:30 to 2:30 /km

            // ACSM running oxygen cost + Swain/Leutholtz (1997) %HRR = %VO2R formula:
            // VO2max = 3.5 + (VO2_submax - 3.5) / %HRR
            let vo2Submax = 0.2 * speedMPerMin + 3.5
            let hrrFrac = min(0.98, max(0.45, (avgHR - clampedRHR) / hrReserve))
            let estVO2 = min(85.0, max(22.0, 3.5 + (vo2Submax - 3.5) / hrrFrac))
            let efficiency = speedMPerMin / avgHR // meters per heartbeat

            vo2Points.append(VO2TrendPoint(
                id: run.id,
                date: run.date,
                estimatedVO2max: estVO2,
                efficiencyMetersPerBeat: efficiency,
                distanceKm: run.distanceMeters / 1000.0
            ))
        }

        // Smooth VO2max lightly (3-run rolling average) for stable headline figure
        let latestVO2: Double? = {
            guard !vo2Points.isEmpty else { return nil }
            let recent = vo2Points.suffix(3)
            return recent.reduce(0.0) { $0 + $1.estimatedVO2max } / Double(recent.count)
        }()

        let vo2Delta: Double? = {
            guard vo2Points.count >= 2, let last = vo2Points.last else { return nil }
            let cutoff = last.date.addingTimeInterval(-30.0 * 86_400.0)
            let earlierPoints = vo2Points.dropLast()
            let baseline = earlierPoints.first(where: { $0.date >= cutoff }) ?? earlierPoints.last
            guard let base = baseline else { return nil }
            return last.estimatedVO2max - base.estimatedVO2max
        }()

        return ThresholdAndVO2Summary(
            lt1HeartRateBPM: lt1BPM,
            lt2HeartRateBPM: lt2BPM,
            lt1SampleCount: lt1HRs.count,
            lt1ActivityCount: lt1ActIDs.count,
            vo2Trend: vo2Points,
            latestVO2max: latestVO2,
            vo2Delta30Days: vo2Delta,
            latestEfficiencyMetersPerBeat: vo2Points.last?.efficiencyMetersPerBeat
        )
    }

    private static func weightedMedian(_ pairs: [(hr: Double, weight: Double)]) -> Double {
        let sorted = pairs.sorted { $0.hr < $1.hr }
        let totalW = sorted.reduce(0.0) { $0 + $1.weight }
        var acc = 0.0
        for item in sorted {
            acc += item.weight
            if acc >= totalW * 0.5 {
                return item.hr
            }
        }
        return sorted.last?.hr ?? 140.0
    }
}

// MARK: - 4. Training-to-Sleep Synergy („Was macht mein Training mit meinem Schlaf?“)

public struct SynergyBucketStats: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let nightCount: Int
    public let avgScore: Double?
    public let avgRestingHR: Double?
    public let avgRMSSD: Double?
    public let avgDeepPercent: Double?
    public let avgHammockHours: Double?
}

public struct TrainingSleepSynergySummary: Sendable, Equatable {
    public let pairedNightCount: Int
    public let buckets: [SynergyBucketStats]
    public let insights: [String]
}

public enum TrainingSleepSynergyAnalyzer {
    public struct NightInput: Sendable {
        public let startDate: Date
        public let score: Int?
        public let restingHR: Double?
        public let avgRMSSD: Double?
        public let deepPercent: Double?
        public let hammockHoursAfterOnset: Double?

        public init(
            startDate: Date,
            score: Int?,
            restingHR: Double?,
            avgRMSSD: Double?,
            deepPercent: Double?,
            hammockHoursAfterOnset: Double?
        ) {
            self.startDate = startDate
            self.score = score
            self.restingHR = restingHR
            self.avgRMSSD = avgRMSSD
            self.deepPercent = deepPercent
            self.hammockHoursAfterOnset = hammockHoursAfterOnset
        }
    }

    public struct WorkoutInput: Sendable {
        public let startDate: Date
        public let endDate: Date
        public let trimp: Double
        public let highZoneMinutes: Double

        public init(startDate: Date, endDate: Date, trimp: Double, highZoneMinutes: Double) {
            self.startDate = startDate
            self.endDate = endDate
            self.trimp = trimp
            self.highZoneMinutes = highZoneMinutes
        }
    }

    public static func analyze(
        nights: [NightInput],
        workouts: [WorkoutInput],
        calendar: Calendar = .current
    ) -> TrainingSleepSynergySummary {
        var restDays: [NightInput] = []
        var daytimeTraining: [NightInput] = []
        var eveningTraining: [NightInput] = []
        var highLoadDays: [NightInput] = []

        for night in nights {
            let lookback = night.startDate.addingTimeInterval(-18.0 * 3600.0)
            let dayWorkouts = workouts.filter { $0.endDate >= lookback && $0.endDate <= night.startDate }
            let totalTRIMP = dayWorkouts.reduce(0.0) { $0 + $1.trimp }
            let totalHighZone = dayWorkouts.reduce(0.0) { $0 + $1.highZoneMinutes }

            if dayWorkouts.isEmpty || totalTRIMP < 15.0 {
                restDays.append(night)
            } else {
                let endedLate = dayWorkouts.contains { w in
                    let hoursBeforeSleep = night.startDate.timeIntervalSince(w.endDate) / 3600.0
                    let comps = calendar.dateComponents([.hour, .minute], from: w.endDate)
                    let mins = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
                    // Evening training: ended at/after 18:30 (not an early-morning workout > 10h before bed)
                    // OR ended within 4.5 hours of bedtime (including late-night post-midnight finishes).
                    return (mins >= 18 * 60 + 30 && hoursBeforeSleep <= 10.0) || hoursBeforeSleep <= 4.5
                }
                if endedLate {
                    eveningTraining.append(night)
                } else {
                    daytimeTraining.append(night)
                }
                if totalTRIMP >= 80.0 || totalHighZone >= 15.0 {
                    highLoadDays.append(night)
                }
            }
        }

        let restStats = summarize(id: "rest", title: "Ruhetag", list: restDays)
        let dayStats = summarize(id: "day", title: "Tag-Training (< 18:30)", list: daytimeTraining)
        let eveStats = summarize(id: "evening", title: "Abend-Training (ab 18:30)", list: eveningTraining)
        let hardStats = summarize(id: "hard", title: "Hohe Belastung (TRIMP ≥ 80)", list: highLoadDays)

        let buckets = [restStats, dayStats, eveStats, hardStats].filter { $0.nightCount > 0 }
        var insights: [String] = []

        if let rRHR = restStats.avgRestingHR, let eRHR = eveStats.avgRestingHR, restStats.nightCount >= 1, eveStats.nightCount >= 1 {
            let diff = eRHR - rRHR
            if diff >= 2.0 {
                insights.append(String(format: "Nach Abend-Training (ab 18:30) liegt dein nächtlicher Ruhepuls im Schnitt +%.1f bpm höher als an Ruhetagen.", diff))
            } else if diff <= -1.5 {
                insights.append(String(format: "Abend-Training scheint dein Herz nicht zu belasten – dein Ruhepuls ist sogar %.1f bpm niedriger.", abs(diff)))
            }
        }

        if let rRMSSD = restStats.avgRMSSD, let hRMSSD = hardStats.avgRMSSD, rRMSSD > 5.0 {
            let pct = ((hRMSSD - rRMSSD) / rRMSSD) * 100.0
            if pct <= -8.0 {
                insights.append(String(format: "Nach intensiven Einheiten (TRIMP ≥ 80) sinkt deine nächtliche RMSSD um ca. %.0f %% – plane danach bewusst extra Schlaf ein.", abs(pct)))
            } else if pct >= 5.0 {
                insights.append(String(format: "Sehr gute Anpassung: Selbst nach intensiven Einheiten bleibt deine nächtliche HRV stabil (+%.0f %%).", pct))
            }
        }

        if let rHam = restStats.avgHammockHours, let eHam = eveStats.avgHammockHours {
            let diffH = eHam - rHam
            if diffH >= 0.5 {
                insights.append(String(format: "Abendliches Training verschiebt deinen Hängematten-Tiefpunkt im Schnitt um +%.1f Std. nach hinten.", diffH))
            }
        }

        if let dScore = dayStats.avgScore, let eScore = eveStats.avgScore {
            let diffS = dScore - eScore
            if diffS >= 4.0 {
                insights.append(String(format: "Tagsüber zu trainieren bringt dir im Schnitt +%.0f Schlaf-Score-Punkte gegenüber Abend-Einheiten.", diffS))
            }
        }

        if insights.isEmpty && !nights.isEmpty {
            insights.append("Sammle weitere Nächte nach Ruhetagen, Tag- und Abend-Trainings, um deine persönlichen Belastungs-zu-Schlaf-Muster noch präziser herauszuarbeiten.")
        }

        return TrainingSleepSynergySummary(
            pairedNightCount: nights.count,
            buckets: buckets,
            insights: insights
        )
    }

    private static func summarize(id: String, title: String, list: [NightInput]) -> SynergyBucketStats {
        let scores = list.compactMap(\.score).map(Double.init)
        let rhrs = list.compactMap(\.restingHR)
        let rmssds = list.compactMap(\.avgRMSSD)
        let deeps = list.compactMap(\.deepPercent)
        let hams = list.compactMap(\.hammockHoursAfterOnset)

        return SynergyBucketStats(
            id: id,
            title: title,
            nightCount: list.count,
            avgScore: avg(scores),
            avgRestingHR: avg(rhrs),
            avgRMSSD: avg(rmssds),
            avgDeepPercent: avg(deeps),
            avgHammockHours: avg(hams)
        )
    }

    private static func avg(_ vals: [Double]) -> Double? {
        guard !vals.isEmpty else { return nil }
        return vals.reduce(0, +) / Double(vals.count)
    }
}

// MARK: - 5. Sleep Regularity (Bedtime & Wake Consistency / Social Jetlag)

public struct SleepSchedulePoint: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let date: Date
    /// Hours relative to 18:00 (e.g., 23:00 = 5.0, 01:00 = 7.0, 07:30 = 13.5) for continuous midnight-crossing charts.
    public let onsetHoursFrom18: Double
    public let wakeHoursFrom18: Double
}

public struct SleepRegularitySummary: Sendable, Equatable {
    public let regularityScore: Int // 0...100
    public let onsetStdMinutes: Double
    public let wakeStdMinutes: Double
    public let avgOnsetMinutesOfDay: Int // 0...1439
    public let avgWakeMinutesOfDay: Int  // 0...1439
    public let points: [SleepSchedulePoint]
}

public enum SleepRegularityAnalyzer {
    public struct NightScheduleInput: Sendable {
        public let id: UUID
        public let date: Date
        public let onset: Date
        public let wake: Date
        public init(id: UUID, date: Date, onset: Date, wake: Date) {
            self.id = id; self.date = date; self.onset = onset; self.wake = wake
        }
    }

    public static func analyze(nights: [NightScheduleInput], calendar: Calendar = .current) -> SleepRegularitySummary? {
        // Exclude short naps / aborted recordings (< 180 min) so they cannot distort bedtime regularity
        let validNights = nights
            .filter { $0.wake.timeIntervalSince($0.onset) >= 180.0 * 60.0 }
            .sorted { $0.date < $1.date }
        guard validNights.count >= 2 else { return nil }

        var onsetMinsRaw: [Double] = []
        var wakeMinsRaw: [Double] = []
        var pts: [SleepSchedulePoint] = []

        for n in validNights {
            let oClock = clockMinutesOfDay(for: n.onset, calendar: calendar)
            let wClock = clockMinutesOfDay(for: n.wake, calendar: calendar)
            onsetMinsRaw.append(oClock)
            wakeMinsRaw.append(wClock)

            let o18 = minutesSince18(for: n.onset, calendar: calendar)
            let durMin = min(960.0, max(1.0, n.wake.timeIntervalSince(n.onset) / 60.0))
            pts.append(SleepSchedulePoint(
                id: n.id,
                date: n.date,
                onsetHoursFrom18: o18 / 60.0,
                wakeHoursFrom18: (o18 + durMin) / 60.0
            ))
        }

        let (avgOnsetClock, stdO) = circularMeanAndSD(onsetMinsRaw)
        let (avgWakeClock, stdW) = circularMeanAndSD(wakeMinsRaw)
        let combinedStd = 0.5 * (stdO + stdW)

        // Score 100 at <= 15 min SD, linearly down to 20 at 120 min SD
        let rawScore = 100.0 - max(0.0, (combinedStd - 15.0) / 105.0) * 80.0
        let score = min(100, max(10, Int(rawScore.rounded())))

        return SleepRegularitySummary(
            regularityScore: score,
            onsetStdMinutes: stdO,
            wakeStdMinutes: stdW,
            avgOnsetMinutesOfDay: avgOnsetClock,
            avgWakeMinutesOfDay: avgWakeClock,
            points: pts
        )
    }

    private static func clockMinutesOfDay(for date: Date, calendar: Calendar) -> Double {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    private static func circularMeanAndSD(_ minutes: [Double]) -> (meanClockMin: Int, sdMin: Double) {
        guard !minutes.isEmpty else { return (0, 0) }
        var sumSin = 0.0
        var sumCos = 0.0
        for m in minutes {
            let angle = (m / 1440.0) * 2.0 * .pi
            sumSin += sin(angle)
            sumCos += cos(angle)
        }
        var meanAngle = atan2(sumSin, sumCos)
        if meanAngle < 0 { meanAngle += 2.0 * .pi }
        let meanMin = (meanAngle / (2.0 * .pi)) * 1440.0
        let unwrapped = minutes.map { m -> Double in
            var d = m - meanMin
            if d > 720.0 { d -= 1440.0 }
            if d < -720.0 { d += 1440.0 }
            return meanMin + d
        }
        let sd = stdDev(unwrapped, mean: meanMin)
        return (Int(meanMin.rounded()) % 1440, sd)
    }

    private static func minutesSince18(for date: Date, calendar: Calendar) -> Double {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let raw = Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
        return raw >= 18.0 * 60.0 ? (raw - 18.0 * 60.0) : (raw + 6.0 * 60.0)
    }

    private static func stdDev(_ vals: [Double], mean: Double) -> Double {
        guard vals.count >= 2 else { return 0 }
        let varSum = vals.reduce(0.0) { $0 + ($1 - mean) * ($1 - mean) }
        return (varSum / Double(vals.count - 1)).squareRoot()
    }
}

// MARK: - 6. Weekly / Monthly Activity Buckets & Personal Bests (PBs)

public struct ActivityPeriodBucket: Sendable, Equatable, Identifiable {
    public let id: String
    public let label: String
    public let distanceKm: Double
    public let trimp: Double
    public let durationMinutes: Double
    public let sessionCount: Int
}

public struct PersonalBestEntry: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let valueText: String
    public let detailText: String
    public let date: Date
}

public enum ActivitySummaryAnalyzer {
    public struct WorkoutSummaryInput: Sendable {
        public let date: Date
        public let activityType: ActivityType
        public let distanceMeters: Double
        public let durationSeconds: Double
        public let trimp: Double
        public let hrr1MinDrop: Int?
        public let bestEfforts: [BestEffort]

        public init(
            date: Date,
            activityType: ActivityType,
            distanceMeters: Double,
            durationSeconds: Double,
            trimp: Double,
            hrr1MinDrop: Int?,
            bestEfforts: [BestEffort]
        ) {
            self.date = date
            self.activityType = activityType
            self.distanceMeters = distanceMeters
            self.durationSeconds = durationSeconds
            self.trimp = trimp
            self.hrr1MinDrop = hrr1MinDrop
            self.bestEfforts = bestEfforts
        }
    }

    public static func weeklyBuckets(
        workouts: [WorkoutSummaryInput],
        weeks: Int = 8,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ActivityPeriodBucket] {
        var cal = calendar
        cal.firstWeekday = 2 // Monday
        let thisWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)

        var out: [ActivityPeriodBucket] = []
        for offset in stride(from: weeks - 1, through: 0, by: -1) {
            guard let start = cal.date(byAdding: .weekOfYear, value: -offset, to: thisWeek),
                  let end = cal.date(byAdding: .day, value: 7, to: start) else { continue }
            let matching = workouts.filter { $0.date >= start && $0.date < end }
            let wkNum = cal.component(.weekOfYear, from: start)
            out.append(ActivityPeriodBucket(
                id: "W-\(offset)-\(wkNum)",
                label: "KW \(wkNum)",
                distanceKm: matching.reduce(0.0) { $0 + $1.distanceMeters / 1000.0 },
                trimp: matching.reduce(0.0) { $0 + $1.trimp },
                durationMinutes: matching.reduce(0.0) { $0 + $1.durationSeconds / 60.0 },
                sessionCount: matching.count
            ))
        }
        return out
    }

    public static func monthlyBuckets(
        workouts: [WorkoutSummaryInput],
        months: Int = 6,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> [ActivityPeriodBucket] {
        let df = DateFormatter()
        df.locale = Locale(identifier: "de_DE")
        df.dateFormat = "MMM"
        let thisMonth = calendar.dateInterval(of: .month, for: now)?.start ?? calendar.startOfDay(for: now)

        var out: [ActivityPeriodBucket] = []
        for offset in stride(from: months - 1, through: 0, by: -1) {
            guard let start = calendar.date(byAdding: .month, value: -offset, to: thisMonth),
                  let end = calendar.date(byAdding: .month, value: 1, to: start) else { continue }
            let matching = workouts.filter { $0.date >= start && $0.date < end }
            out.append(ActivityPeriodBucket(
                id: "M-\(offset)",
                label: df.string(from: start),
                distanceKm: matching.reduce(0.0) { $0 + $1.distanceMeters / 1000.0 },
                trimp: matching.reduce(0.0) { $0 + $1.trimp },
                durationMinutes: matching.reduce(0.0) { $0 + $1.durationSeconds / 60.0 },
                sessionCount: matching.count
            ))
        }
        return out
    }

    public static func personalBests(workouts: [WorkoutSummaryInput]) -> [PersonalBestEntry] {
        var entries: [PersonalBestEntry] = []

        // Fastest 1 km, 3 km, 5 km, 10 km across runs
        for label in ["1 km", "3 km", "5 km", "10 km"] {
            var best: (effort: BestEffort, date: Date)?
            for w in workouts where w.activityType == .running {
                if let eff = w.bestEfforts.first(where: { $0.label == label }) {
                    if best == nil || eff.durationSeconds < best!.effort.durationSeconds {
                        best = (eff, w.date)
                    }
                }
            }
            if let b = best, b.effort.paceSecondsPerKm.isFinite {
                let totalPaceSec = max(0, Int(b.effort.paceSecondsPerKm.rounded()))
                let m = totalPaceSec / 60
                let s = totalPaceSec % 60
                entries.append(PersonalBestEntry(
                    id: "pb-\(label)",
                    title: "Schnellste \(label)",
                    valueText: formatTime(b.effort.durationSeconds),
                    detailText: String(format: "%d:%02d /km", m, s),
                    date: b.date
                ))
            }
        }

        // Longest single activity
        if let longest = workouts.filter({ $0.distanceMeters >= 500 }).max(by: { $0.distanceMeters < $1.distanceMeters }) {
            entries.append(PersonalBestEntry(
                id: "pb-distance",
                title: "Längste Distanz",
                valueText: String(format: "%.2f km", longest.distanceMeters / 1000.0).replacingOccurrences(of: ".", with: ","),
                detailText: longest.activityType.displayName,
                date: longest.date
            ))
        }

        // Best 1-min HRR drop
        if let bestHRR = workouts.compactMap({ w -> (Int, Date, String)? in
            guard let h = w.hrr1MinDrop, h > 0 else { return nil }
            return (h, w.date, w.activityType.displayName)
        }).max(by: { $0.0 < $1.0 }) {
            entries.append(PersonalBestEntry(
                id: "pb-hrr",
                title: "Beste HRR (1 Min)",
                valueText: "-\(bestHRR.0) bpm",
                detailText: bestHRR.2,
                date: bestHRR.1
            ))
        }

        // Highest TRIMP session
        if let maxTrimp = workouts.filter({ $0.trimp >= 10 }).max(by: { $0.trimp < $1.trimp }) {
            entries.append(PersonalBestEntry(
                id: "pb-trimp",
                title: "Höchster TRIMP",
                valueText: "\(Int(maxTrimp.trimp.rounded()))",
                detailText: maxTrimp.activityType.displayName,
                date: maxTrimp.date
            ))
        }

        return entries
    }

    private static func formatTime(_ sec: Double) -> String {
        guard sec.isFinite else { return "0:00 min" }
        let total = max(0, Int(sec.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d min", m, s)
    }
}
