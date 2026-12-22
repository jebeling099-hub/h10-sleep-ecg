import Foundation

public enum ReadinessLevel: String, Sendable, Codable {
    case optimal
    case good
    case moderate
    case low

    public var displayName: String {
        switch self {
        case .optimal: return "Optimal"
        case .good: return "Gut bereit"
        case .moderate: return "Mäßig – dosieren"
        case .low: return "Erholung priorisieren"
        }
    }
}

public struct ReadinessFactor: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let valueText: String
    /// 0...1 normalized quality
    public let normalizedScore: Double

    public init(id: String, name: String, valueText: String, normalizedScore: Double) {
        self.id = id
        self.name = name
        self.valueText = valueText
        self.normalizedScore = normalizedScore
    }
}

public struct ReadinessResult: Sendable, Equatable {
    public let score: Int // 0...100
    public let level: ReadinessLevel
    public let recommendation: String
    public let factors: [ReadinessFactor]
    public let basedOnDate: Timestamp

    public init(
        score: Int,
        level: ReadinessLevel,
        recommendation: String,
        factors: [ReadinessFactor],
        basedOnDate: Timestamp
    ) {
        self.score = score
        self.level = level
        self.recommendation = recommendation
        self.factors = factors
        self.basedOnDate = basedOnDate
    }
}

/// Computes a daily Oura/Whoop-style Readiness Score (0...100) from the latest night's sleep,
/// overnight HRV & resting HR vs. causal 30-night personal baseline, prior-day high-intensity
/// activity strain, and optional subjective morning check-in.
public enum ReadinessCalculator {
    public static func calculate(
        latestNightDate: Timestamp,
        sleepResult: SleepAnalysisResult,
        history: [HistoricalNightMetrics],
        userAge: Int,
        priorDayHighZoneMinutes: Double = 0.0,
        subjectiveRecovery: Int? = nil
    ) -> ReadinessResult {
        var factors: [ReadinessFactor] = []
        var weightedSum = 0.0
        var totalWeight = 0.0

        // 1. Sleep quality & duration (35%)
        let sleepNorm = min(1.0, max(0.0, Double(sleepResult.score) / 100.0))
        weightedSum += sleepNorm * 0.35
        totalWeight += 0.35
        factors.append(ReadinessFactor(
            id: "sleep",
            name: "Schlafqualität",
            valueText: "Score \(sleepResult.score)/100",
            normalizedScore: sleepNorm
        ))

        // 2. Recovery (HRV + RHR vs causal personal baseline, 45%)
        let recoveryPts = SleepAnalyzer.scoreRecovery(
            restingHR: sleepResult.restingHR,
            avgRMSSD: sleepResult.avgRMSSD,
            userAge: userAge,
            currentDate: latestNightDate,
            history: history
        )
        let recoveryNorm = min(1.0, max(0.0, Double(recoveryPts) / 10.0))
        weightedSum += recoveryNorm * 0.45
        totalWeight += 0.45

        let hrText: String = {
            guard let hr = sleepResult.restingHR, hr.isFinite, hr > 20 && hr < 200 else { return "–" }
            return "\(Int(hr.rounded())) bpm"
        }()
        let hrvText: String = {
            guard let r = sleepResult.avgRMSSD, r.isFinite, r >= 0 && r < 1000 else { return "–" }
            return "\(Int(r.rounded())) ms"
        }()
        factors.append(ReadinessFactor(
            id: "autonomic",
            name: "HRV & Ruhepuls",
            valueText: "\(hrvText) · \(hrText)",
            normalizedScore: recoveryNorm
        ))

        // 3. Prior-day high-intensity load (Zone 4+5 minutes in last 24 h, 10%)
        // 0–30 min intense load = 1.0 (fresh), 90+ min = 0.35 (fatigued)
        let safeHighZoneMin = priorDayHighZoneMinutes.isFinite ? max(0.0, priorDayHighZoneMinutes) : 0.0
        let strainNorm: Double
        if safeHighZoneMin <= 25.0 {
            strainNorm = 1.0
        } else {
            strainNorm = max(0.30, 1.0 - (safeHighZoneMin - 25.0) / 100.0)
        }
        weightedSum += strainNorm * 0.10
        totalWeight += 0.10
        let strainLabel = safeHighZoneMin < 1.0
            ? "Keine hohe Vorbelastung"
            : "\(Int(safeHighZoneMin.rounded())) min Zone 4–5"
        factors.append(ReadinessFactor(
            id: "strain",
            name: "Vorbelastung (24 h)",
            valueText: strainLabel,
            normalizedScore: strainNorm
        ))

        // 4. Optional subjective morning check-in (10%)
        if let subj = subjectiveRecovery, (1...5).contains(subj) {
            let subjNorm = Double(subj - 1) / 4.0
            weightedSum += subjNorm * 0.10
            totalWeight += 0.10
            factors.append(ReadinessFactor(
                id: "subjective",
                name: "Morgen-Gefühl",
                valueText: "\(subj) / 5",
                normalizedScore: subjNorm
            ))
        }

        let rawScore = totalWeight > 0 ? (weightedSum / totalWeight) * 100.0 : 50.0
        let score = min(100, max(0, Int(rawScore.rounded())))

        let level: ReadinessLevel
        let recommendation: String
        if score >= 85 {
            level = .optimal
            recommendation = "Sehr gute vegetative Erholung – ideal für intensives Training oder fordernde Aufgaben."
        } else if score >= 70 {
            level = .good
            recommendation = "Solide Basis für normale Belastung und moderates Training."
        } else if score >= 50 {
            level = .moderate
            recommendation = "Leicht reduzierte Erholung – heute eher locker bewegen, Stress begrenzen und früh schlafen."
        } else {
            level = .low
            recommendation = "Körper braucht Regeneration – intensives Training pausieren und auf Schlaf & Ruhe achten."
        }

        return ReadinessResult(
            score: score,
            level: level,
            recommendation: recommendation,
            factors: factors,
            basedOnDate: latestNightDate
        )
    }
}
