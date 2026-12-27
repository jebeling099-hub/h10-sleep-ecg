import Foundation

// MARK: - 7. Optimal-Schrittfrequenz-Finder (ACC + Puls kombiniert)

public struct CadenceBucketStat: Sendable, Equatable, Identifiable {
    public var id: Int { centerSPM }
    public let centerSPM: Int
    public let sampleCount: Int
    public let avgBounceCm: Double
    public let avgHR: Double?
    public let efficiencyScore: Double
}

public struct OptimalCadenceResult: Sendable, Equatable {
    public let recommendedSPM: Int
    public let currentAvgSPM: Int
    public let buckets: [CadenceBucketStat]
    public let summary: String
}

// MARK: - 8. Atem-Schritt-Kopplung (Locomotor-Respiratory Coupling)

public struct LRCSummary: Sendable, Equatable {
    public let ratioLabel: String
    public let ratioValue: Double
    public let couplingPercent: Double
    public let avgCadenceSPM: Double
    public let avgRespBPM: Double
    public let assessment: String
}

// MARK: - 9. Laufökonomie-Index pro Kilometer

public struct SplitEconomyItem: Sendable, Equatable, Identifiable {
    public var id: Int { kmIndex }
    public let kmIndex: Int
    public let economyScore: Int
    public let avgCadenceSPM: Double?
    public let avgBounceCm: Double?
    public let hrPerSpeedIndex: Double?
}

// MARK: - 10. Intelligenter Negative-Split-Pacer

public struct NegativeSplitPlan: Sendable, Codable, Equatable {
    public var targetDistanceKm: Double
    public var targetDurationMinutes: Double
    /// How much faster the second half is compared to the first (e.g. 0.03 = 3 % faster finish).
    public var negativeSplitFactor: Double

    public init(targetDistanceKm: Double = 10.0, targetDurationMinutes: Double = 55.0, negativeSplitFactor: Double = 0.03) {
        self.targetDistanceKm = max(1.0, min(100.0, targetDistanceKm))
        self.targetDurationMinutes = max(5.0, min(600.0, targetDurationMinutes))
        self.negativeSplitFactor = max(0.0, min(0.08, negativeSplitFactor))
    }

    public var averagePaceSecPerKm: Double {
        (targetDurationMinutes * 60.0) / max(0.1, targetDistanceKm)
    }

    /// Target pace (sec/km) for a given current distance in km (smooth transition across 0...60% → 60...100%).
    public func targetPaceSecPerKm(atDistanceKm km: Double) -> Double {
        let avg = averagePaceSecPerKm
        let frac = max(0.0, min(1.0, km / max(0.1, targetDistanceKm)))
        let halfDelta = negativeSplitFactor * 0.5
        // First half slightly slower (+halfDelta), finishing faster (-halfDelta)
        let modifier = (frac < 0.60)
            ? halfDelta
            : halfDelta - ((frac - 0.60) / 0.40) * (negativeSplitFactor * 1.15)
        return avg * (1.0 + modifier)
    }

    public func liveFeedback(currentDistanceKm: Double, currentPaceSecPerKm: Double?) -> (deltaSecPerKm: Double, label: String, isTooFast: Bool)? {
        guard let pace = currentPaceSecPerKm, pace.isFinite, pace > 120, pace < 1800 else { return nil }
        let target = targetPaceSecPerKm(atDistanceKm: currentDistanceKm)
        let delta = pace - target // negative = faster than target
        if delta < -12 {
            return (delta, "Etwas zu schnell (\(Int(abs(delta).rounded())) s/km unter Ziel)", true)
        } else if delta > 15 {
            return (delta, "Leicht hinter Ziel (+\(Int(delta.rounded())) s/km)", false)
        } else {
            return (delta, "Perfekt im Negative-Split-Plan", false)
        }
    }
}

// MARK: - 11. Wochen-Zielring (km / Zone-2-Stunden)

public enum WeeklyGoalMetric: String, Sendable, Codable, CaseIterable, Identifiable {
    case distanceKm
    case zone2Hours

    public var id: String { rawValue }
    public var displayName: String {
        switch self {
        case .distanceKm: return "Kilometer"
        case .zone2Hours: return "Zone-2-Std."
        }
    }
}

public struct WeeklyGoalConfig: Sendable, Codable, Equatable {
    public var metric: WeeklyGoalMetric
    public var targetValue: Double

    public init(metric: WeeklyGoalMetric = .distanceKm, targetValue: Double = 30.0) {
        self.metric = metric
        self.targetValue = max(1.0, targetValue)
    }
}

public struct WeeklyGoalProgress: Sendable, Equatable {
    public let currentValue: Double
    public let targetValue: Double
    public let metric: WeeklyGoalMetric
    public let workoutCount: Int
    public let progressFraction: Double
    public let unitLabel: String
}

public enum RunningPerformanceMetrics {
    // MARK: 7. Optimal-Schrittfrequenz-Finder

    public struct DynamicsSample: Sendable {
        public let cadenceSPM: Double
        public let bounceCm: Double
        public let hr: Double?

        public init(cadenceSPM: Double, bounceCm: Double, hr: Double?) {
            self.cadenceSPM = cadenceSPM
            self.bounceCm = bounceCm
            self.hr = hr
        }
    }

    public static func findOptimalCadence(samples: [DynamicsSample]) -> OptimalCadenceResult? {
        let valid = samples.filter {
            $0.cadenceSPM.isFinite && $0.cadenceSPM >= 135 && $0.cadenceSPM <= 215 &&
            $0.bounceCm.isFinite && $0.bounceCm >= 2.0 && $0.bounceCm <= 18.0
        }
        guard valid.count >= 8 else { return nil }

        // Group into 5-spm buckets
        var groups: [Int: [DynamicsSample]] = [:]
        for s in valid {
            let bucket = Int((s.cadenceSPM / 5.0).rounded()) * 5
            groups[bucket, default: []].append(s)
        }

        let avgBounceGlobal = valid.reduce(0.0) { $0 + $1.bounceCm } / Double(valid.count)
        let validHRs = valid.compactMap(\.hr).filter { $0.isFinite && $0 > 60 }
        let avgHRGlobal = validHRs.isEmpty ? nil : (validHRs.reduce(0, +) / Double(validHRs.count))

        var stats: [CadenceBucketStat] = []
        for (center, list) in groups where list.count >= 2 {
            let avgB = list.reduce(0.0) { $0 + $1.bounceCm } / Double(list.count)
            let hrs = list.compactMap(\.hr).filter { $0.isFinite && $0 > 60 }
            let avgH = hrs.isEmpty ? nil : (hrs.reduce(0, +) / Double(hrs.count))

            // Lower bounce & lower HR yield higher efficiency score (0...100)
            let bouncePenalty = (avgB - avgBounceGlobal) / max(1.0, avgBounceGlobal) * 45.0
            let hrPenalty: Double = {
                guard let h = avgH, let g = avgHRGlobal, g > 60 else { return 0 }
                return (h - g) / g * 60.0
            }()
            let eff = max(10.0, min(100.0, 80.0 - bouncePenalty - hrPenalty))
            stats.append(CadenceBucketStat(
                centerSPM: center,
                sampleCount: list.count,
                avgBounceCm: avgB,
                avgHR: avgH,
                efficiencyScore: eff
            ))
        }

        guard let best = stats.max(by: { $0.efficiencyScore < $1.efficiencyScore }) else { return nil }
        let overallCad = Int((valid.reduce(0.0) { $0 + $1.cadenceSPM } / Double(valid.count)).rounded())
        stats.sort { $0.centerSPM < $1.centerSPM }

        let summary: String
        if abs(best.centerSPM - overallCad) <= 3 {
            summary = "Deine aktuelle Schrittfrequenz (~ \(overallCad) spm) liegt bereits genau im Effizienz-Optimum."
        } else {
            let diff = best.centerSPM - overallCad
            let dir = diff > 0 ? "höhere" : "tiefere"
            summary = "Dein bester Bereich lag bei ~ \(best.centerSPM) spm (\(abs(diff)) spm \(dir) Kadenz → geringerer Aufprall / ruhigerer Puls)."
        }

        return OptimalCadenceResult(
            recommendedSPM: best.centerSPM,
            currentAvgSPM: overallCad,
            buckets: stats,
            summary: summary
        )
    }

    // MARK: 8. Atem-Schritt-Kopplung (Locomotor-Respiratory Coupling)

    public static func computeLRC(cadenceSamplesSPM: [Double], respSamplesBPM: [Double]) -> LRCSummary? {
        let validCad = cadenceSamplesSPM.filter { $0.isFinite && $0 >= 130 && $0 <= 215 }
        let validResp = respSamplesBPM.filter { $0.isFinite && $0 >= 8 && $0 <= 65 }
        guard validCad.count >= 4, validResp.count >= 4 else { return nil }

        let avgCad = validCad.reduce(0, +) / Double(validCad.count)
        let avgResp = validResp.reduce(0, +) / Double(validResp.count)
        let ratio = avgCad / max(1.0, avgResp) // steps per breath

        // Match nearest classic running coupling pattern (total steps per breath cycle)
        let patterns: [(label: String, steps: Double)] = [
            ("2:1", 3.0),
            ("2:2", 4.0),
            ("3:2", 5.0),
            ("3:3", 6.0),
            ("4:3", 7.0),
            ("4:4", 8.0)
        ]
        let nearest = patterns.min(by: { abs($0.steps - ratio) < abs($1.steps - ratio) }) ?? ("3:2", 5.0)

        // How tightly aligned is the ratio to an integer step count?
        let distToNearest = abs(nearest.steps - ratio)
        let couplingPct = max(20.0, min(100.0, (1.0 - distToNearest / 1.5) * 100.0))

        let assessment: String
        if ratio < 3.4 {
            assessment = "Kurzer, intensiver Atem-Takt (\(nearest.label)) – typisch für Tempo-/Schwellenläufe."
        } else if ratio <= 5.6 {
            assessment = "Sehr harmonische Ausdauer-Kopplung (\(nearest.label)) – ideal für effizientes Laufen."
        } else {
            assessment = "Sehr ruhige, tiefe Atmung (\(nearest.label)) – lockere Grundlagen-Intensität."
        }

        return LRCSummary(
            ratioLabel: nearest.label,
            ratioValue: ratio,
            couplingPercent: couplingPct,
            avgCadenceSPM: avgCad,
            avgRespBPM: avgResp,
            assessment: assessment
        )
    }

    // MARK: 9. Laufökonomie-Index pro Kilometer

    public struct SplitEconomyInput: Sendable {
        public let kmIndex: Int
        public let paceSecondsPerKm: Double
        public let avgHR: Double?
        public let avgCadenceSPM: Double?
        public let avgBounceCm: Double?

        public init(kmIndex: Int, paceSecondsPerKm: Double, avgHR: Double?, avgCadenceSPM: Double?, avgBounceCm: Double?) {
            self.kmIndex = kmIndex
            self.paceSecondsPerKm = paceSecondsPerKm
            self.avgHR = avgHR
            self.avgCadenceSPM = avgCadenceSPM
            self.avgBounceCm = avgBounceCm
        }
    }

    /// Computes a relative 0...100 running economy score per kilometer combining
    /// cardiac cost (HR per speed), cadence stability, and vertical oscillation (bounce).
    public static func computeEconomyPerKm(inputs: [SplitEconomyInput]) -> [SplitEconomyItem] {
        guard !inputs.isEmpty else { return [] }

        let costs: [Double] = inputs.compactMap { sp in
            guard sp.paceSecondsPerKm.isFinite, sp.paceSecondsPerKm > 120,
                  let hr = sp.avgHR, hr.isFinite, hr > 60 else { return nil }
            let metersPerMin = 1000.0 / (sp.paceSecondsPerKm / 60.0)
            return hr / max(1.0, metersPerMin) // beats per meter
        }
        let baselineCost = costs.isEmpty ? nil : (costs.reduce(0, +) / Double(costs.count))

        return inputs.map { sp in
            var score = 80.0
            var hrPerSpeed: Double?
            if sp.paceSecondsPerKm.isFinite, sp.paceSecondsPerKm > 120,
               let hr = sp.avgHR, hr.isFinite, hr > 60 {
                let metersPerMin = 1000.0 / (sp.paceSecondsPerKm / 60.0)
                let cost = hr / max(1.0, metersPerMin)
                hrPerSpeed = cost
                if let base = baselineCost, base > 0 {
                    score -= ((cost - base) / base) * 120.0
                }
            }
            if let b = sp.avgBounceCm, b.isFinite, b > 0 {
                // Lower bounce (~6–8 cm) rewarded, excessive bounce (> 10 cm) slightly penalized
                score -= max(0, b - 7.5) * 3.5
            }
            if let c = sp.avgCadenceSPM, c.isFinite, c > 100 {
                score += min(6.0, max(-6.0, (c - 170.0) * 0.35))
            }
            let clamped = Int(max(15.0, min(100.0, score.rounded())))
            return SplitEconomyItem(
                kmIndex: sp.kmIndex,
                economyScore: clamped,
                avgCadenceSPM: sp.avgCadenceSPM,
                avgBounceCm: sp.avgBounceCm,
                hrPerSpeedIndex: hrPerSpeed
            )
        }
    }

    // MARK: 11. Wochen-Zielring

    public struct WeeklyWorkoutInput: Sendable {
        public let date: Date
        public let distanceMeters: Double
        public let zone2Seconds: Double

        public init(date: Date, distanceMeters: Double, zone2Seconds: Double) {
            self.date = date
            self.distanceMeters = max(0, distanceMeters)
            self.zone2Seconds = max(0, zone2Seconds)
        }
    }

    public static func computeWeeklyGoalProgress(
        workouts: [WeeklyWorkoutInput],
        config: WeeklyGoalConfig,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WeeklyGoalProgress {
        var cal = calendar
        cal.firstWeekday = 2 // Monday
        let startOfWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? cal.startOfDay(for: now)

        let thisWeek = workouts.filter { $0.date >= startOfWeek && $0.date <= now.addingTimeInterval(3600) }
        let current: Double
        let unit: String
        switch config.metric {
        case .distanceKm:
            current = thisWeek.reduce(0.0) { $0 + $1.distanceMeters / 1000.0 }
            unit = "km"
        case .zone2Hours:
            current = thisWeek.reduce(0.0) { $0 + $1.zone2Seconds / 3600.0 }
            unit = "h"
        }

        let frac = max(0.0, min(1.0, current / max(0.1, config.targetValue)))
        return WeeklyGoalProgress(
            currentValue: current,
            targetValue: config.targetValue,
            metric: config.metric,
            workoutCount: thisWeek.count,
            progressFraction: frac,
            unitLabel: unit
        )
    }
}
