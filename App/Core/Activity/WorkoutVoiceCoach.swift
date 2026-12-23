import Foundation
import AVFoundation
import H10Analysis

struct VoiceCoachConfig: Codable, Equatable, Sendable {
    var isEnabled: Bool = true
    /// Time interval in minutes (`0` = off, `1, 2, 3, 5, 10, 15, 20, 30`).
    var timeIntervalMinutes: Int = 5
    /// Distance interval in meters (`0` = off, `500, 1000, 2000, 5000`).
    var distanceIntervalMeters: Int = 1000

    // Content toggles
    var includeCurrentHR: Bool = true
    var includeAvgHR: Bool = true
    var includeHRZone: Bool = true
    var includeDFAAlpha1: Bool = true
    var includeHRV: Bool = false
    var includeDuration: Bool = true
    var includeDistance: Bool = true
    var includeCurrentPaceOrSpeed: Bool = true
    var includeAvgPaceOrSpeed: Bool = false
    var includeCadence: Bool = false
    var includeElevation: Bool = false

    // Event alerts
    var announceZoneAlerts: Bool = true
    var announceDFAThreshold: Bool = false
    var announceAutoPause: Bool = true
    var announceIntervals: Bool = true

    // Voice & sound
    var voiceIdentifier: String = ""
    var speechRate: Double = 0.52
    var volume: Double = 0.90

    static let `default` = VoiceCoachConfig()

    private enum CodingKeys: String, CodingKey {
        case isEnabled, timeIntervalMinutes, distanceIntervalMeters
        case includeCurrentHR, includeAvgHR, includeHRZone, includeDFAAlpha1, includeHRV
        case includeDuration, includeDistance, includeCurrentPaceOrSpeed, includeAvgPaceOrSpeed
        case includeCadence, includeElevation
        case announceZoneAlerts, announceDFAThreshold, announceAutoPause, announceIntervals
        case voiceIdentifier, speechRate, volume
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        timeIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .timeIntervalMinutes) ?? 5
        distanceIntervalMeters = try c.decodeIfPresent(Int.self, forKey: .distanceIntervalMeters) ?? 1000
        includeCurrentHR = try c.decodeIfPresent(Bool.self, forKey: .includeCurrentHR) ?? true
        includeAvgHR = try c.decodeIfPresent(Bool.self, forKey: .includeAvgHR) ?? true
        includeHRZone = try c.decodeIfPresent(Bool.self, forKey: .includeHRZone) ?? true
        includeDFAAlpha1 = try c.decodeIfPresent(Bool.self, forKey: .includeDFAAlpha1) ?? true
        includeHRV = try c.decodeIfPresent(Bool.self, forKey: .includeHRV) ?? false
        includeDuration = try c.decodeIfPresent(Bool.self, forKey: .includeDuration) ?? true
        includeDistance = try c.decodeIfPresent(Bool.self, forKey: .includeDistance) ?? true
        includeCurrentPaceOrSpeed = try c.decodeIfPresent(Bool.self, forKey: .includeCurrentPaceOrSpeed) ?? true
        includeAvgPaceOrSpeed = try c.decodeIfPresent(Bool.self, forKey: .includeAvgPaceOrSpeed) ?? false
        includeCadence = try c.decodeIfPresent(Bool.self, forKey: .includeCadence) ?? false
        includeElevation = try c.decodeIfPresent(Bool.self, forKey: .includeElevation) ?? false
        announceZoneAlerts = try c.decodeIfPresent(Bool.self, forKey: .announceZoneAlerts) ?? true
        announceDFAThreshold = try c.decodeIfPresent(Bool.self, forKey: .announceDFAThreshold) ?? false
        announceAutoPause = try c.decodeIfPresent(Bool.self, forKey: .announceAutoPause) ?? true
        announceIntervals = try c.decodeIfPresent(Bool.self, forKey: .announceIntervals) ?? true
        voiceIdentifier = try c.decodeIfPresent(String.self, forKey: .voiceIdentifier) ?? ""
        speechRate = try c.decodeIfPresent(Double.self, forKey: .speechRate) ?? 0.52
        volume = try c.decodeIfPresent(Double.self, forKey: .volume) ?? 0.90
    }
}

struct VoiceCoachSnapshot: Sendable {
    var activityType: ActivityType
    var durationSeconds: TimeInterval
    var distanceMeters: Double
    var currentHR: Int?
    var avgHR: Double?
    var zone: HeartRateZone?
    var dfaAlpha1: Double?
    var rmssd: Double?
    var currentPaceSecPerKm: Double?
    var currentSpeedKmh: Double
    var avgPaceSecPerKm: Double?
    var avgSpeedKmh: Double?
    var cadenceSPM: Double?
    var elevationGainMeters: Double
}

struct VoiceOption: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
}

/// Configurable German hands-free audio coach (`AVSpeechSynthesizer` with `.duckOthers`)
/// for periodic time/distance updates, HR/DFA-alpha1/HRV/pace/cadence metrics, zone & DFA threshold alerts,
/// auto-pause, and interval transitions.
@MainActor
final class WorkoutVoiceCoach: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var lastZoneAlertTime: Date = .distantPast
    private var lastDFAAlertTime: Date = .distantPast
    private var lastOffRouteTime: Date = .distantPast
    private var activeUtterance: AVSpeechUtterance?
    private var isAudioSessionActive: Bool = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    static func availableVoices() -> [VoiceOption] {
        let all = AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("de") || $0.language.hasPrefix("en") }

        let sorted = all.sorted { a, b in
            let aDe = a.language.hasPrefix("de")
            let bDe = b.language.hasPrefix("de")
            if aDe != bDe { return aDe }
            if a.quality.rawValue != b.quality.rawValue {
                return a.quality.rawValue > b.quality.rawValue
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }

        var options: [VoiceOption] = [
            VoiceOption(id: "", label: "Systemstandard (Deutsch)")
        ]
        for v in sorted {
            let langLabel = v.language.hasPrefix("de") ? "Deutsch" : "Englisch"
            let qualLabel: String
            switch v.quality {
            case .premium: qualLabel = " · Premium"
            case .enhanced: qualLabel = " · Erweitert"
            default: qualLabel = ""
            }
            options.append(VoiceOption(id: v.identifier, label: "\(v.name) (\(langLabel)\(qualLabel))"))
        }
        return options
    }

    func speak(_ text: String, config: VoiceCoachConfig = .default) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .word)
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        isAudioSessionActive = true

        let utterance = AVSpeechUtterance(string: trimmed)
        if !config.voiceIdentifier.isEmpty, let customVoice = AVSpeechSynthesisVoice(identifier: config.voiceIdentifier) {
            utterance.voice = customVoice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "de-DE")
        }
        utterance.rate = Float(min(0.68, max(0.30, config.speechRate)))
        utterance.volume = Float(min(1.0, max(0.15, config.volume)))
        activeUtterance = utterance
        synthesizer.speak(utterance)
    }

    func announcePeriodicUpdate(header: String?, snapshot: VoiceCoachSnapshot, config: VoiceCoachConfig) {
        let message = composeAnnouncement(header: header, snapshot: snapshot, config: config)
        speak(message, config: config)
    }

    func preview(config: VoiceCoachConfig) {
        let sample = VoiceCoachSnapshot(
            activityType: .running,
            durationSeconds: 18 * 60 + 25,
            distanceMeters: 3000,
            currentHR: 148,
            avgHR: 143,
            zone: .zone2,
            dfaAlpha1: 0.82,
            rmssd: 28,
            currentPaceSecPerKm: 332,
            currentSpeedKmh: 10.8,
            avgPaceSecPerKm: 345,
            avgSpeedKmh: 10.4,
            cadenceSPM: 172,
            elevationGainMeters: 42
        )
        let msg = composeAnnouncement(header: "Test-Ansage.", snapshot: sample, config: config)
        speak(msg, config: config)
    }

    func composeAnnouncement(header: String?, snapshot: VoiceCoachSnapshot, config: VoiceCoachConfig) -> String {
        var parts: [String] = []
        if let h = header, !h.isEmpty {
            parts.append(h)
        }

        if config.includeDistance && snapshot.distanceMeters >= 50 {
            let km = snapshot.distanceMeters / 1000.0
            let kmStr = String(format: "%.1f", km).replacingOccurrences(of: ".", with: ",")
            parts.append("Distanz \(kmStr) Kilometer.")
        }

        if config.includeDuration && snapshot.durationSeconds >= 5 {
            parts.append("Zeit \(spokenDuration(snapshot.durationSeconds)).")
        }

        // Heart rate group
        var hrParts: [String] = []
        if config.includeCurrentHR, let hr = snapshot.currentHR {
            hrParts.append("Puls \(hr)")
        }
        if config.includeAvgHR, let avg = snapshot.avgHR {
            hrParts.append("Schnitt \(Int(avg.rounded()))")
        }
        if config.includeHRZone, let z = snapshot.zone {
            hrParts.append(z.shortName)
        }
        if !hrParts.isEmpty {
            parts.append(hrParts.joined(separator: ", ") + ".")
        }

        if config.includeDFAAlpha1, let dfa = snapshot.dfaAlpha1 {
            let dfaStr = String(format: "%.2f", dfa).replacingOccurrences(of: ".", with: ",")
            let stateLabel: String
            if dfa >= 0.75 {
                stateLabel = "aerob"
            } else if dfa >= 0.50 {
                stateLabel = "Übergang"
            } else {
                stateLabel = "anaerob"
            }
            parts.append("DFA Alpha 1: \(dfaStr), \(stateLabel).")
        }

        if config.includeHRV, let rmssd = snapshot.rmssd {
            parts.append("HRV \(Int(rmssd.rounded())) Millisekunden.")
        }

        let isCycling = snapshot.activityType == .cycling || snapshot.activityType == .indoorCycling
        if config.includeCurrentPaceOrSpeed {
            if isCycling && snapshot.currentSpeedKmh > 0.5 {
                let spd = String(format: "%.1f", snapshot.currentSpeedKmh).replacingOccurrences(of: ".", with: ",")
                parts.append("Aktuelles Tempo \(spd) km/h.")
            } else if let pace = snapshot.currentPaceSecPerKm, pace.isFinite, pace >= 60 && pace <= 2400 {
                parts.append("Aktuelle Pace \(spokenPace(pace)).")
            }
        }

        if config.includeAvgPaceOrSpeed {
            if isCycling, let avgSpd = snapshot.avgSpeedKmh, avgSpd > 0.5 {
                let spd = String(format: "%.1f", avgSpd).replacingOccurrences(of: ".", with: ",")
                parts.append("Schnitt \(spd) km/h.")
            } else if let avgPace = snapshot.avgPaceSecPerKm, avgPace.isFinite, avgPace >= 60 && avgPace <= 2400 {
                parts.append("Durchschnitts-Pace \(spokenPace(avgPace)).")
            }
        }

        if config.includeCadence, let cad = snapshot.cadenceSPM, cad >= 40 {
            parts.append("Kadenz \(Int(cad.rounded())) Schritte pro Minute.")
        }

        if config.includeElevation && snapshot.elevationGainMeters >= 5 {
            parts.append("Höhenmeter \(Int(snapshot.elevationGainMeters.rounded())) Meter.")
        }

        if parts.isEmpty {
            return "Training aktiv."
        }
        return parts.joined(separator: " ")
    }

    func announceZoneAlertIfNeeded(currentZone: HeartRateZone, targetZone: HeartRateZone, config: VoiceCoachConfig) {
        guard config.announceZoneAlerts else { return }
        let now = Date()
        guard now.timeIntervalSince(lastZoneAlertTime) >= 45.0 else { return }
        if currentZone.rawValue > targetZone.rawValue {
            lastZoneAlertTime = now
            speak("Puls in \(currentZone.shortName), bitte leicht Tempo drosseln.", config: config)
        } else if currentZone.rawValue < targetZone.rawValue && targetZone.rawValue >= 3 {
            lastZoneAlertTime = now
            speak("Puls unter Zielzone, Tempo leicht erhöhen.", config: config)
        }
    }

    func announceDFAThresholdIfNeeded(dfa: Double, config: VoiceCoachConfig) {
        guard config.announceDFAThreshold else { return }
        let now = Date()
        guard now.timeIntervalSince(lastDFAAlertTime) >= 90.0 else { return }
        if dfa < 0.50 {
            lastDFAAlertTime = now
            let dfaStr = String(format: "%.2f", dfa).replacingOccurrences(of: ".", with: ",")
            speak("Hinweis: DFA Alpha 1 bei \(dfaStr), oberhalb der anaeroben Schwelle.", config: config)
        } else if dfa < 0.75 {
            lastDFAAlertTime = now
            let dfaStr = String(format: "%.2f", dfa).replacingOccurrences(of: ".", with: ",")
            speak("Hinweis: DFA Alpha 1 bei \(dfaStr), aerobe Schwelle erreicht.", config: config)
        }
    }

    func announceInterval(_ label: String, config: VoiceCoachConfig) {
        guard config.announceIntervals else { return }
        speak(label, config: config)
    }

    func announceAutoPause(_ paused: Bool, config: VoiceCoachConfig) {
        guard config.announceAutoPause else { return }
        speak(paused ? "Training pausiert." : "Training fortgesetzt.", config: config)
    }

    func announceOffRouteIfNeeded(config: VoiceCoachConfig) {
        let now = Date()
        guard now.timeIntervalSince(lastOffRouteTime) >= 35.0 else { return }
        lastOffRouteTime = now
        speak("Hinweis: Du bist abseits der geladenen Route.", config: config)
    }

    func stop() {
        activeUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        lastZoneAlertTime = .distantPast
        lastDFAAlertTime = .distantPast
        lastOffRouteTime = .distantPast
        deactivateAudioSessionIfNeeded()
    }

    private func spokenDuration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hrs = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hrs > 0 {
            return "\(hrs) Stunden \(mins) Minuten"
        } else if mins > 0 {
            return secs > 0 ? "\(mins) Minuten \(secs)" : "\(mins) Minuten"
        } else {
            return "\(secs) Sekunden"
        }
    }

    private func spokenPace(_ secPerKm: Double) -> String {
        let totalSec = Int(secPerKm.rounded())
        let mins = totalSec / 60
        let secs = totalSec % 60
        return "\(mins) Minuten \(secs)"
    }

    private func deactivateAudioSessionIfNeeded() {
        guard isAudioSessionActive else { return }
        isAudioSessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            if self.activeUtterance === utterance {
                self.activeUtterance = nil
                if !synthesizer.isSpeaking {
                    self.deactivateAudioSessionIfNeeded()
                }
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            if self.activeUtterance === utterance {
                self.activeUtterance = nil
                if !synthesizer.isSpeaking {
                    self.deactivateAudioSessionIfNeeded()
                }
            }
        }
    }
}
