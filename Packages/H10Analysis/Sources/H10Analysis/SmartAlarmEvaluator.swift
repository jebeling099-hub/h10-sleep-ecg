import Foundation

public enum SmartAlarmTriggerReason: String, Sendable, Codable, CaseIterable {
    case microArousal
    case lightSleepTransition
    case targetTimeFallback
    case smartSnoozeRelapse

    public var displayName: String {
        switch self {
        case .microArousal: return "Wach / Mikro-Arousal"
        case .lightSleepTransition: return "Leichtschlaf-Übergang"
        case .targetTimeFallback: return "Zielzeit erreicht"
        case .smartSnoozeRelapse: return "Smart-Snooze (Puls abgefallen)"
        }
    }
}

public struct SmartAlarmDecision: Sendable, Equatable {
    public let shouldTrigger: Bool
    public let reason: SmartAlarmTriggerReason?
    public let windowProgress: Double // 0...1 inside wake window

    public init(shouldTrigger: Bool, reason: SmartAlarmTriggerReason?, windowProgress: Double) {
        self.shouldTrigger = shouldTrigger
        self.reason = reason
        self.windowProgress = windowProgress
    }
}

/// Causal real-time wake-window evaluator for the Polar H10 Smart Alarm.
/// Evaluates the latest epochs against overnight baselines inside `[target - window ... target]`
/// with a progressive ramp and a hard fallback at `targetTime`.
public enum SmartAlarmEvaluator {
    /// Computes the next upcoming Date for `(hour, minute)` strictly after `now`.
    public static func nextTargetDate(hour: Int, minute: Int, from now: Date, calendar: Calendar = .current) -> Date {
        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        let todayCandidate = calendar.date(from: comps) ?? now.addingTimeInterval(3600)
        if todayCandidate.timeIntervalSince(now) > 60.0 {
            return todayCandidate
        }
        return calendar.date(byAdding: .day, value: 1, to: todayCandidate) ?? todayCandidate.addingTimeInterval(86_400)
    }

    /// Evaluates whether the smart alarm should trigger right now.
    public static func evaluate(
        now: Timestamp,
        targetTime: Timestamp,
        windowMinutes: Int,
        recentEpochs: [EpochSummary],
        nightMedianHR: Double?,
        nightMedianRMSSD: Double?
    ) -> SmartAlarmDecision {
        let windowSec = max(60.0, Double(max(1, windowMinutes)) * 60.0)
        let windowStart = targetTime - windowSec

        // 1. Before wake window: never trigger
        if now < windowStart {
            return SmartAlarmDecision(shouldTrigger: false, reason: nil, windowProgress: 0.0)
        }

        // 2. Hard safety fallback at or past target time
        if now >= targetTime {
            return SmartAlarmDecision(shouldTrigger: true, reason: .targetTimeFallback, windowProgress: 1.0)
        }

        let progress = min(1.0, max(0.0, (now - windowStart) / windowSec))

        // Require at least one recent epoch from the last 2 minutes for physiological triggering
        guard let latest = recentEpochs.last, (now - (latest.start + latest.duration)) <= 120.0 else {
            return SmartAlarmDecision(shouldTrigger: false, reason: nil, windowProgress: progress)
        }

        let recentWindow = Array(recentEpochs.suffix(4))
        let latestAct = latest.activity
        let latestHR = latest.meanHR

        // 3. Stage 1: Immediate trigger on clear movement / micro-arousal / HR surge
        if let act = latestAct, act >= 25.0 {
            return SmartAlarmDecision(shouldTrigger: true, reason: .microArousal, windowProgress: progress)
        }
        if let hr = latestHR, let medHR = nightMedianHR, hr >= medHR + 8.0 {
            return SmartAlarmDecision(shouldTrigger: true, reason: .microArousal, windowProgress: progress)
        }

        // 4. Stage 2: Light-sleep transition with progressive ramp across the wake window
        // Avoid waking out of deep sleep (low HR + very still) or quiet stable REM.
        let isDeepLike: Bool = {
            let veryStill = (latestAct ?? 5.0) < 8.0
            if let hr = latestHR, let medHR = nightMedianHR {
                return veryStill && hr <= medHR - 1.5
            }
            return false
        }()
        if isDeepLike {
            return SmartAlarmDecision(shouldTrigger: false, reason: nil, windowProgress: progress)
        }

        // Detect elevated HRV/HR instability typical of active REM
        let hrVals = recentWindow.compactMap(\.meanHR)
        let hrStd = stdDev(hrVals) ?? 0.0
        let rmssdVals = recentWindow.compactMap(\.rmssd).filter { $0 > 0 && $0 <= 180.0 }
        let rmssdStd = stdDev(rmssdVals) ?? 0.0
        let looksLikeQuietREM = (latestAct ?? 5.0) < 8.0
            && hrStd >= 2.2
            && (nightMedianRMSSD.map { rmssdStd >= max(6.0, $0 * 0.25) } ?? false)

        if looksLikeQuietREM && progress < 0.75 {
            return SmartAlarmDecision(shouldTrigger: false, reason: nil, windowProgress: progress)
        }

        // Dynamic thresholds become gently more permissive as targetTime approaches
        let actThreshold = 16.0 - 9.0 * progress       // 16 mg -> 7 mg
        let hrLiftThreshold = 4.0 - 3.5 * progress     // +4.0 bpm -> +0.5 bpm

        let gentleMove = (latestAct ?? 0.0) >= actThreshold
        let gentleHRLift: Bool = {
            guard let hr = latestHR, let medHR = nightMedianHR else { return false }
            return hr >= medHR + hrLiftThreshold
        }()

        // In the final 25% of the window, any confirmed non-deep light-sleep epoch qualifies
        if gentleMove || gentleHRLift || progress >= 0.75 {
            return SmartAlarmDecision(shouldTrigger: true, reason: .lightSleepTransition, windowProgress: progress)
        }

        return SmartAlarmDecision(shouldTrigger: false, reason: nil, windowProgress: progress)
    }

    /// Smart Snooze check: wakes the user early (after >= 2 min grace period) if HR drops back
    /// into deep-sleep territory (`<= nightMedianHR - 2.0 bpm`) so they don't fall back into deep sleep.
    public static func shouldEndSnoozeEarly(
        now: Timestamp,
        snoozeStart: Timestamp,
        snoozeDurationSeconds: Double,
        currentHR: Double?,
        nightMedianHR: Double?
    ) -> Bool {
        let elapsed = now - snoozeStart
        if elapsed >= snoozeDurationSeconds {
            return true
        }
        guard elapsed >= 120.0,
              let hr = currentHR, hr.isFinite, hr > 30.0,
              let medHR = nightMedianHR, medHR.isFinite else {
            return false
        }
        return hr <= medHR - 2.0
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
}
