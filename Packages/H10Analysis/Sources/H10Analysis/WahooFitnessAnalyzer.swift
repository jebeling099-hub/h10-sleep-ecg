import Foundation

// MARK: - Wahoo / Banister Fitnessscore (hrTSS + CTL / ATL / Form)

public enum FitnessTrendStatus: String, Sendable, Codable, Equatable {
    case calibrating
    case building
    case maintaining
    case detraining

    public var displayName: String {
        switch self {
        case .calibrating: return "Kalibrierung"
        case .building: return "Aufbauend"
        case .maintaining: return "Erhaltend"
        case .detraining: return "Abbauend"
        }
    }

    public var systemImage: String {
        switch self {
        case .calibrating: return "hourglass"
        case .building: return "arrow.up.right"
        case .maintaining: return "arrow.right"
        case .detraining: return "arrow.down.right"
        }
    }
}

public struct DailyFitnessPoint: Sendable, Equatable, Identifiable {
    public let id: Int
    public let date: Date
    public let dailyLoad: Double
    public let workoutCount: Int
    /// Chronic Training Load (CTL, τ = 42 d) — the Wahoo/Banister Fitnessscore.
    public let fitness: Double
    /// Acute Training Load (ATL, τ = 7 d) — short-term Fatigue.
    public let fatigue: Double
    /// Training Stress Balance (TSB = Fitness[t-1] - Fatigue[t-1]) — Form / Freshness entering day `t`.
    public let form: Double

    public init(
        id: Int,
        date: Date,
        dailyLoad: Double,
        workoutCount: Int,
        fitness: Double,
        fatigue: Double,
        form: Double
    ) {
        self.id = id
        self.date = date
        self.dailyLoad = dailyLoad
        self.workoutCount = workoutCount
        self.fitness = fitness
        self.fatigue = fatigue
        self.form = form
    }
}

public struct WahooFitnessSummary: Sendable, Equatable {
    public let currentFitness: Double
    public let currentFatigue: Double
    public let currentForm: Double
    public let delta7Days: Double
    public let weeklyRampRate: Double
    public let isHighRampRate: Bool
    public let load7Days: Double
    public let load28Days: Double
    public let totalWorkoutCount: Int
    public let trackedDays: Int
    public let effectiveLT2BPM: Int
    public let isThresholdCalibrated: Bool
    public let lt2SourceLabel: String
    public let status: FitnessTrendStatus
    /// Complete chronological daily timeline from the first workout (or seed start) through `now`.
    public let timeline: [DailyFitnessPoint]

    public init(
        currentFitness: Double,
        currentFatigue: Double,
        currentForm: Double,
        delta7Days: Double,
        weeklyRampRate: Double,
        isHighRampRate: Bool,
        load7Days: Double,
        load28Days: Double,
        totalWorkoutCount: Int,
        trackedDays: Int,
        effectiveLT2BPM: Int,
        isThresholdCalibrated: Bool,
        lt2SourceLabel: String,
        status: FitnessTrendStatus,
        timeline: [DailyFitnessPoint]
    ) {
        self.currentFitness = currentFitness
        self.currentFatigue = currentFatigue
        self.currentForm = currentForm
        self.delta7Days = delta7Days
        self.weeklyRampRate = weeklyRampRate
        self.isHighRampRate = isHighRampRate
        self.load7Days = load7Days
        self.load28Days = load28Days
        self.totalWorkoutCount = totalWorkoutCount
        self.trackedDays = trackedDays
        self.effectiveLT2BPM = effectiveLT2BPM
        self.isThresholdCalibrated = isThresholdCalibrated
        self.lt2SourceLabel = lt2SourceLabel
        self.status = status
        self.timeline = timeline
    }

    /// Returns the suffix of `timeline` covering at most the last `days` calendar days.
    public func recentPoints(days: Int) -> [DailyFitnessPoint] {
        let clamped = max(7, days)
        guard timeline.count > clamped else { return timeline }
        return Array(timeline.suffix(clamped))
    }
}

/// Pure, deterministic Banister / Wahoo CTL-ATL-TSB Fitnessscore engine calibrated to LT2 (hrTSS).
/// - 60 minutes constant at active LT2 (or 85 % HRmax fallback) equals exactly 100 Load points.
/// - Every rest day is stepped explicitly with `Load = 0`, yielding realistic exponential detraining (`τ = 42 d`).
public enum WahooFitnessAnalyzer {
    public static let ctlTimeConstantDays: Double = 42.0
    public static let atlTimeConstantDays: Double = 7.0
    public static let highRampRateThresholdPerWeek: Double = 7.0

    public struct WorkoutInput: Sendable {
        public let date: Date
        public let durationSeconds: Double
        public let avgHR: Double?
        public let samples: [ActivityHRSample]

        public init(
            date: Date,
            durationSeconds: Double,
            avgHR: Double? = nil,
            samples: [ActivityHRSample] = []
        ) {
            self.date = date
            self.durationSeconds = durationSeconds
            self.avgHR = avgHR
            self.samples = samples
        }
    }

    // MARK: - 1. Physiological Parameter Sanitization & LT2 Resolution

    public struct ResolvedPhysiology: Sendable, Equatable {
        public let maxHR: Double
        public let restingHR: Double
        public let lt2HR: Double
        public let isThresholdCalibrated: Bool
        public let lt2SourceLabel: String
        public let referenceTRIMP60AtLT2: Double
    }

    public static func resolvePhysiology(configuration: HRZoneConfiguration) -> ResolvedPhysiology {
        let safeMax: Double = {
            if configuration.maxHR.isFinite, configuration.maxHR >= 100.0 {
                return min(250.0, configuration.maxHR)
            }
            return 185.0
        }()

        let safeRest: Double = {
            if let r = configuration.restingHR, r.isFinite, r >= 28.0, r < safeMax - 25.0 {
                return r
            }
            return min(60.0, max(35.0, (safeMax * 0.30).rounded()))
        }()

        let rawLT2: Double
        let calibrated: Bool
        let label: String

        if let anchors = configuration.validatedActiveAnchors {
            rawLT2 = Double(anchors.lt2)
            calibrated = true
            switch configuration.mode {
            case .physiologicalLT:
                label = "LT2 \(anchors.lt2) bpm (DFA-α1)"
            case .manualLT:
                label = "LT2 \(anchors.lt2) bpm (Manuell)"
            case .percentageMaxHR:
                label = "LT2 \(anchors.lt2) bpm"
            }
        } else {
            let fallback = (0.85 * safeMax).rounded()
            rawLT2 = fallback
            calibrated = false
            label = "85 % Max-HF (\(Int(fallback)) bpm)"
        }

        // Clamp LT2 strictly inside (HRrest + 15 ... HRmax - 2) so reference TRIMP is always well-conditioned
        let safeLT2 = min(safeMax - 2.0, max(safeRest + 15.0, rawLT2))
        let hrrLT2 = clamp01((safeLT2 - safeRest) / max(25.0, safeMax - safeRest))
        let refTRIMP60 = max(1.0, 60.0 * banisterFactor(hrr: hrrLT2))

        return ResolvedPhysiology(
            maxHR: safeMax,
            restingHR: safeRest,
            lt2HR: safeLT2,
            isThresholdCalibrated: calibrated,
            lt2SourceLabel: label,
            referenceTRIMP60AtLT2: refTRIMP60
        )
    }

    // MARK: - 2. Per-Workout hrTSS Load Calculation

    /// Computes threshold-calibrated workout load (hrTSS) where 60 min at LT2 = 100.0 points.
    /// Integrates the HR time series when available; falls back cleanly to `avgHR` + `durationSeconds`.
    public static func computeWorkoutLoad(
        workout: WorkoutInput,
        configuration: HRZoneConfiguration
    ) -> Double {
        let phys = resolvePhysiology(configuration: configuration)
        return computeWorkoutLoad(workout: workout, physiology: phys)
    }

    public static func computeWorkoutLoad(
        workout: WorkoutInput,
        physiology: ResolvedPhysiology
    ) -> Double {
        let durSec = workout.durationSeconds.isFinite ? max(0.0, workout.durationSeconds) : 0.0
        let reserveSpan = max(25.0, physiology.maxHR - physiology.restingHR)

        let validSamples = workout.samples
            .filter { $0.t.isFinite && $0.hr > 30 && $0.hr <= 255 }
            .sorted { $0.t < $1.t }

        var rawBanisterTRIMP = 0.0
        var integratedSec = 0.0

        if validSamples.count >= 2 {
            for i in 0..<(validSamples.count - 1) {
                let dt = validSamples[i + 1].t - validSamples[i].t
                guard dt.isFinite, dt > 0 else { continue }
                // Cap single sample intervals at 30 s so pauses/dropouts never fabricate training stress
                let clampedDt = min(30.0, dt)
                let midHR = 0.5 * (Double(validSamples[i].hr) + Double(validSamples[i + 1].hr))
                let hrr = clamp01((midHR - physiology.restingHR) / reserveSpan)
                let dtMin = clampedDt / 60.0
                rawBanisterTRIMP += dtMin * banisterFactor(hrr: hrr)
                integratedSec += clampedDt
            }

            // Account for final sample tail or align with known active workout duration when closely matched
            if integratedSec > 0, durSec > 0 {
                let ratio = durSec / integratedSec
                if ratio > 0.75 && ratio < 1.35 {
                    rawBanisterTRIMP *= ratio
                    integratedSec = durSec
                }
            }
        }

        // Fallback to average HR + duration if time series was empty or unusable
        if integratedSec <= 0.0 {
            guard durSec > 0 else { return 0.0 }
            let fallbackHR: Double? = {
                if let avg = workout.avgHR, avg.isFinite, avg > 30 {
                    return avg
                }
                if let only = validSamples.first {
                    return Double(only.hr)
                }
                return nil
            }()
            guard let hr = fallbackHR else { return 0.0 }
            let hrr = clamp01((hr - physiology.restingHR) / reserveSpan)
            let dtMin = durSec / 60.0
            rawBanisterTRIMP = dtMin * banisterFactor(hrr: hrr)
        }

        guard rawBanisterTRIMP.isFinite, rawBanisterTRIMP > 0 else { return 0.0 }
        let hrTSS = 100.0 * (rawBanisterTRIMP / physiology.referenceTRIMP60AtLT2)
        guard hrTSS.isFinite, hrTSS >= 0 else { return 0.0 }
        // Cap single-session extreme outliers (e.g. corrupted 24h duration) at 1200 TSS
        return min(1200.0, hrTSS)
    }

    // MARK: - 3. Chronological Daily CTL / ATL / Form Aggregator

    /// Aggregates daily load across every calendar day from the first workout (or `seedStartDate`) through `now`,
    /// explicitly stepping rest days with `Load = 0` so abstinence causes realistic exponential fitness decay.
    public static func analyze(
        workouts: [WorkoutInput],
        configuration: HRZoneConfiguration,
        initialFitnessSeed: Double = 0.0,
        initialFatigueSeed: Double? = nil,
        seedStartDate: Date? = nil,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WahooFitnessSummary {
        let phys = resolvePhysiology(configuration: configuration)
        let today = calendar.startOfDay(for: now)

        var dailyLoadByDay: [Date: Double] = [:]
        var workoutCountByDay: [Date: Int] = [:]
        var earliestDay: Date?
        var validWorkoutCount = 0

        for w in workouts {
            let day = calendar.startOfDay(for: w.date)
            guard day <= today else { continue }
            let load = computeWorkoutLoad(workout: w, physiology: phys)
            dailyLoadByDay[day, default: 0.0] += load
            workoutCountByDay[day, default: 0] += 1
            validWorkoutCount += 1
            if let currentEarliest = earliestDay {
                if day < currentEarliest { earliestDay = day }
            } else {
                earliestDay = day
            }
        }

        if let explicitStart = seedStartDate {
            let normalizedSeedStart = calendar.startOfDay(for: explicitStart)
            if normalizedSeedStart <= today {
                if let currentEarliest = earliestDay {
                    earliestDay = min(currentEarliest, normalizedSeedStart)
                } else {
                    earliestDay = normalizedSeedStart
                }
            }
        }

        let safeFitnessSeed = initialFitnessSeed.isFinite ? max(0.0, initialFitnessSeed) : 0.0
        let safeFatigueSeed: Double = {
            if let f = initialFatigueSeed, f.isFinite {
                return max(0.0, f)
            }
            return safeFitnessSeed
        }()

        guard let startDay = earliestDay else {
            return WahooFitnessSummary(
                currentFitness: safeFitnessSeed,
                currentFatigue: safeFatigueSeed,
                currentForm: safeFitnessSeed - safeFatigueSeed,
                delta7Days: 0.0,
                weeklyRampRate: 0.0,
                isHighRampRate: false,
                load7Days: 0.0,
                load28Days: 0.0,
                totalWorkoutCount: 0,
                trackedDays: 0,
                effectiveLT2BPM: Int(phys.lt2HR.rounded()),
                isThresholdCalibrated: phys.isThresholdCalibrated,
                lt2SourceLabel: phys.lt2SourceLabel,
                status: .calibrating,
                timeline: []
            )
        }

        // Hard safety guard (max 3,650 days = 10 years) BEFORE reserving capacity for malformed ancient timestamps
        let earliestAllowed = calendar.date(byAdding: .day, value: -3650, to: today).map { calendar.startOfDay(for: $0) } ?? startDay
        let effectiveStart = max(startDay, earliestAllowed)

        var fitness = safeFitnessSeed
        var fatigue = safeFatigueSeed
        var timeline: [DailyFitnessPoint] = []
        let approxDays = min(3660, max(1, (calendar.dateComponents([.day], from: effectiveStart, to: today).day ?? 0) + 1))
        timeline.reserveCapacity(approxDays)

        var cursor = effectiveStart
        var idx = 0

        while cursor <= today {
            let day = calendar.startOfDay(for: cursor)
            let load = dailyLoadByDay[day] ?? 0.0
            let count = workoutCountByDay[day] ?? 0

            // Form entering day `t`: Form[t] = Fitness[t-1] - Fatigue[t-1]
            let formToday = fitness - fatigue

            // Exponential moving averages (Banister / Coggan discrete daily step):
            // Fitness[t] = Fitness[t-1] + (Load[t] - Fitness[t-1]) / 42
            // Fatigue[t] = Fatigue[t-1] + (Load[t] - Fatigue[t-1]) / 7
            fitness = fitness + (load - fitness) / ctlTimeConstantDays
            fatigue = fatigue + (load - fatigue) / atlTimeConstantDays

            timeline.append(DailyFitnessPoint(
                id: idx,
                date: day,
                dailyLoad: load,
                workoutCount: count,
                fitness: fitness,
                fatigue: fatigue,
                form: formToday
            ))

            idx += 1
            guard let next = calendar.date(byAdding: .day, value: 1, to: day).map({ calendar.startOfDay(for: $0) }),
                  next > day else {
                break
            }
            cursor = next
        }

        let currentFitness = timeline.last?.fitness ?? safeFitnessSeed
        let currentFatigue = timeline.last?.fatigue ?? safeFatigueSeed
        let currentForm = timeline.last?.form ?? (safeFitnessSeed - safeFatigueSeed)

        let fitness7DaysAgo: Double = {
            if timeline.count > 7 {
                return timeline[timeline.count - 1 - 7].fitness
            }
            return safeFitnessSeed
        }()

        let delta7 = currentFitness - fitness7DaysAgo
        let weeklyRamp = delta7
        let isHighRamp = weeklyRamp > highRampRateThresholdPerWeek

        let load7 = timeline.suffix(7).reduce(0.0) { $0 + $1.dailyLoad }
        let load28 = timeline.suffix(28).reduce(0.0) { $0 + $1.dailyLoad }

        let status: FitnessTrendStatus = {
            if validWorkoutCount < 2 && currentFitness < 3.0 && safeFitnessSeed == 0.0 {
                return .calibrating
            }
            if delta7 >= 0.8 {
                return .building
            }
            if delta7 <= -0.8 {
                return .detraining
            }
            return .maintaining
        }()

        return WahooFitnessSummary(
            currentFitness: currentFitness,
            currentFatigue: currentFatigue,
            currentForm: currentForm,
            delta7Days: delta7,
            weeklyRampRate: weeklyRamp,
            isHighRampRate: isHighRamp,
            load7Days: load7,
            load28Days: load28,
            totalWorkoutCount: validWorkoutCount,
            trackedDays: timeline.count,
            effectiveLT2BPM: Int(phys.lt2HR.rounded()),
            isThresholdCalibrated: phys.isThresholdCalibrated,
            lt2SourceLabel: phys.lt2SourceLabel,
            status: status,
            timeline: timeline
        )
    }

    // MARK: - Private Math Helpers

    @inline(__always)
    private static func clamp01(_ x: Double) -> Double {
        guard x.isFinite else { return 0.0 }
        return min(1.0, max(0.0, x))
    }

    @inline(__always)
    private static func banisterFactor(hrr: Double) -> Double {
        hrr * 0.64 * exp(1.92 * hrr)
    }
}
