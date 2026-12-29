import Foundation
import H10Analysis

enum AppFormatters {
    private static let germanLocale = Locale(identifier: "de_DE")

    // Thread-safe value-type format styles (replace non-thread-safe shared DateFormatter instances).
    private static let timeStyle = Date.FormatStyle(locale: germanLocale)
        .hour(.twoDigits(amPM: .omitted))
        .minute(.twoDigits)

    private static let timeWithSecondsStyle = Date.FormatStyle(locale: germanLocale)
        .hour(.twoDigits(amPM: .omitted))
        .minute(.twoDigits)
        .second(.twoDigits)

    private static let dayHeaderStyle = Date.FormatStyle(locale: germanLocale)
        .weekday(.wide)
        .day()
        .month(.wide)
        .year()

    private static let shortDateStyle = Date.FormatStyle(locale: germanLocale)
        .day(.twoDigits)
        .month(.twoDigits)
        .year()

    private static let shortDateTimeStyle = Date.FormatStyle(locale: germanLocale)
        .day(.twoDigits)
        .month(.twoDigits)
        .year()
        .hour(.twoDigits(amPM: .omitted))
        .minute(.twoDigits)

    private static let nightRowDateStyle = Date.FormatStyle(locale: germanLocale)
        .weekday(.abbreviated)
        .day()
        .month(.abbreviated)
        .year()

    static func time(_ date: Date) -> String {
        date.formatted(timeStyle)
    }

    static func time(timestamp: Timestamp?) -> String {
        guard let timestamp, timestamp.isFinite else { return "–" }
        return Date(timeIntervalSince1970: timestamp).formatted(timeStyle)
    }

    static func timeWithSeconds(_ date: Date) -> String {
        date.formatted(timeWithSecondsStyle)
    }

    static func shortDate(_ date: Date) -> String {
        date.formatted(shortDateStyle)
    }

    static func shortDateTime(_ date: Date) -> String {
        date.formatted(shortDateTimeStyle)
    }

    static func nightRowDate(_ date: Date) -> String {
        date.formatted(nightRowDateStyle)
    }

    static func dayHeader(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return "Heute"
        }
        if cal.isDateInYesterday(date) {
            return "Gestern"
        }
        return date.formatted(dayHeaderStyle)
    }

    static func duration(minutes: Double) -> String {
        guard minutes.isFinite else { return "0 min" }
        let total = max(0, Int(minutes.rounded()))
        let hours = total / 60
        let mins = total % 60
        if hours > 0 {
            return "\(hours) h \(mins) min"
        }
        return "\(mins) min"
    }

    static func timer(seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "00:00:00" }
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    static func value(_ number: Double?, decimals: Int = 0, unit: String = "") -> String {
        guard let number, number.isFinite else { return "–" }
        let formatted = number.formatted(
            .number
                .precision(.fractionLength(decimals))
                .locale(germanLocale)
        )
        return unit.isEmpty ? formatted : "\(formatted) \(unit)"
    }

    static func percent(_ fraction: Double) -> String {
        guard fraction.isFinite else { return "0 %" }
        let clamped = max(0, min(1, fraction))
        return "\(Int((clamped * 100).rounded())) %"
    }

    /// Returns a guaranteed finite, strictly ascending `ClosedRange<Double>` for Swift Charts axes.
    static func safeChartDomain(lower: Double, upper: Double, minSpan: Double = 1.0, fallback: ClosedRange<Double> = 0.0...100.0) -> ClosedRange<Double> {
        guard lower.isFinite, upper.isFinite else { return fallback }
        let lo = min(lower, upper)
        let hi = max(lower, upper)
        let safeSpan = max(1e-6, minSpan)
        return lo...max(hi, lo + safeSpan)
    }

    /// Deterministically downsamples large chart series (e.g. 6,000+ workout samples or 1,000+ sleep epochs)
    /// to at most `maxCount` evenly spaced points while always preserving the first and last point.
    static func downsampleChartPoints<T>(_ points: [T], maxCount: Int = 240) -> [T] {
        guard maxCount >= 2, points.count > maxCount else { return points }
        var out: [T] = []
        out.reserveCapacity(maxCount)
        let lastIdx = points.count - 1
        let step = Double(lastIdx) / Double(maxCount - 1)
        for i in 0..<maxCount {
            let idx = min(lastIdx, Int((Double(i) * step).rounded()))
            out.append(points[idx])
        }
        return out
    }
}

enum AppExternalLinks {
    static let geminiAPIKeyURL: URL? = URL(string: "https://aistudio.google.com/apikey")
    static let stravaAPISettingsURL: URL? = URL(string: "https://www.strava.com/settings/api")
}

extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

enum DisclaimerCopy {
    static let shortNotice = "Kein Medizinprodukt – alle Auswertungen dienen nur der persönlichen Information und ersetzen keine ärztliche Diagnose."

    static let fullText = """
    H10 Sleep & ECG ist kein Medizinprodukt und nicht für medizinische Diagnosen, Behandlungen oder die Überwachung lebensbedrohlicher Zustände zugelassen.

    Die automatische Erkennung von Herzrhythmus-Auffälligkeiten (wie VES, SVES, Pausen oder Vorhofflimmern-Verdacht) sowie die Schlafphasen-Auswertung basieren auf heuristischen Algorithmen und können falsch-positive oder falsch-negative Ergebnisse liefern.

    Bei Beschwerden, Schwindel, Brustschmerzen, Atemnot oder Unsicherheit wenden Sie sich bitte umgehend an eine Ärztin, einen Arzt oder den Notruf.
    """
}
