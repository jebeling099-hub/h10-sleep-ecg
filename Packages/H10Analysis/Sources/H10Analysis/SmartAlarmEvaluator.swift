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

    public var explanation: String {
        switch self {
        case .microArousal:
            return "Im Weckfenster wurde eine deutliche Bewegung oder ein Pulsanstieg (Mikro-Arousal) erkannt."
        case .lightSleepTransition:
            return "Im Weckfenster lag eine ruhige Leichtschlaf-Phase ohne Tiefschlaf- oder stabile REM-Signale vor."
        case .targetTimeFallback:
            return "Die späteste eingestellte Weckzeit wurde erreicht (Sicherheits-Wecker)."
        case .smartSnoozeRelapse:
            return "Während des Schlummerns ist der Puls wieder unter den Nacht-Median gefallen (Gefahr von Tiefschlaf)."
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
        nextTargetDate(
            weekdayHour: hour,
            weekdayMinute: minute,
            weekendHour: hour,
            weekendMinute: minute,
            weekendEnabled: false,
            from: now,
            calendar: calendar
        )
    }

    /// Computes the next upcoming wake Date, optionally using a separate schedule for Saturday/Sunday mornings.
    public static func nextTargetDate(
        weekdayHour: Int,
        weekdayMinute: Int,
        weekendHour: Int,
        weekendMinute: Int,
        weekendEnabled: Bool,
        from now: Date,
        calendar: Calendar = .current
    ) -> Date {
        for dayOffset in 0...2 {
            guard let dayDate = calendar.date(byAdding: .day, value: dayOffset, to: now) else { continue }
            let wd = calendar.component(.weekday, from: dayDate) // 1 = Sun, 7 = Sat
            let isWeekend = (wd == 1 || wd == 7)
            let h = min(23, max(0, (weekendEnabled && isWeekend) ? weekendHour : weekdayHour))
            let m = min(59, max(0, (weekendEnabled && isWeekend) ? weekendMinute : weekdayMinute))

            var comps = calendar.dateComponents([.year, .month, .day], from: dayDate)
            comps.hour = h
            comps.minute = m
            comps.second = 0
            if let candidate = calendar.date(from: comps), candidate.timeIntervalSince(now) > 60.0 {
                return candidate
            }
        }
        return now.addingTimeInterval(8 * 3600)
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

        // Require at least one recent epoch within ±2 minutes of now (reject stale or future-skewed epochs)
        guard let latest = recentEpochs.last else {
            return SmartAlarmDecision(shouldTrigger: false, reason: nil, windowProgress: progress)
        }
        let lag = now - (latest.start + latest.duration)
        guard lag >= -120.0 && lag <= 120.0 else {
            return SmartAlarmDecision(shouldTrigger: false, reason: nil, windowProgress: progress)
        }

        let recentWindow = Array(recentEpochs.suffix(4))
        let latestAct = latest.activity
        let latestHR = latest.meanHR

        // 3. Stage 1: Immediate trigger on clear awakening / micro-arousal
        // Strong movement (>= 40) always triggers; moderate movement (>= 25) requires >= +4 bpm HR lift
        // early in the window so a harmless single turn in bed does not wake you 28 min early.
        if let act = latestAct {
            if act >= 40.0 {
                return SmartAlarmDecision(shouldTrigger: true, reason: .microArousal, windowProgress: progress)
            }
            if act >= 25.0 {
                let hasHRLift: Bool = {
                    guard let hr = latestHR, let medHR = nightMedianHR else { return true }
                    return hr >= medHR + 4.0
                }()
                if hasHRLift || progress >= 0.70 {
                    return SmartAlarmDecision(shouldTrigger: true, reason: .microArousal, windowProgress: progress)
                }
            }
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

        // In the final 25% of the window, any confirmed non-deep light-sleep epoch with valid signal qualifies
        // (avoid firing early on no-contact epochs with zero HR & ACC data).
        let hasValidPhysioSignal = latest.artifactFraction < 0.8 && (latestHR != nil || latestAct != nil)
        if gentleMove || gentleHRLift || (progress >= 0.75 && hasValidPhysioSignal) {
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
