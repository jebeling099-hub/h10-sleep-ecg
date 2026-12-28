import Foundation
import H10Analysis

enum AppFormatters {
    private static let germanLocale = Locale(identifier: "de_DE")

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = germanLocale
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let timeWithSecondsFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = germanLocale
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static let dayHeaderFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = germanLocale
        f.dateFormat = "EEEE, d. MMMM yyyy"
        return f
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = germanLocale
        f.dateFormat = "dd.MM.yyyy"
        return f
    }()

    private static let shortDateTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = germanLocale
        f.dateFormat = "dd.MM.yyyy, HH:mm"
        return f
    }()

    private static let nightRowDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = germanLocale
        f.dateFormat = "EE, d. MMM yyyy"
        return f
    }()

    static func time(_ date: Date) -> String {
        timeFormatter.string(from: date)
    }

    static func time(timestamp: Timestamp?) -> String {
        guard let timestamp else { return "–" }
        return timeFormatter.string(from: Date(timeIntervalSince1970: timestamp))
    }

    static func timeWithSeconds(_ date: Date) -> String {
        timeWithSecondsFormatter.string(from: date)
    }

    static func shortDate(_ date: Date) -> String {
        shortDateFormatter.string(from: date)
    }

    static func shortDateTime(_ date: Date) -> String {
        shortDateTimeFormatter.string(from: date)
    }

    static func nightRowDate(_ date: Date) -> String {
        nightRowDateFormatter.string(from: date)
    }

    static func dayHeader(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return "Heute"
        }
        if cal.isDateInYesterday(date) {
            return "Gestern"
        }
        return dayHeaderFormatter.string(from: date)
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
