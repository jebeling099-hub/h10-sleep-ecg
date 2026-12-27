import Foundation
import AVFoundation
import H10Analysis

enum VoiceCoachEngine: String, Codable, CaseIterable, Identifiable, Sendable {
    case geminiTTS
    case iosSystem

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .geminiTTS: return "KI-Studio (Gemini)"
        case .iosSystem: return "Lokal (Offline)"
        }
    }
}

enum GeminiVoiceCharacter: String, Codable, CaseIterable, Identifiable, Sendable {
    case cinemaTrailer
    case energeticCoach
    case docuNarrator
    case runningBuddy
    case studioFemale
    case calmMindful
    case sportsCommentator
    case drillSergeant

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .cinemaTrailer: return "Kino-Trailer (Tief & Episch)"
        case .energeticCoach: return "Power-Coach (Motivierend)"
        case .docuNarrator: return "Doku-Sprecher (Souverän & Ruhig)"
        case .runningBuddy: return "Lauf-Buddy (Locker & Sympathisch)"
        case .studioFemale: return "Studio-Sprecherin (Klar & Modern)"
        case .calmMindful: return "Ausdauer-Guide (Warm & Entspannt)"
        case .sportsCommentator: return "Live-Kommentator (Mitreißend)"
        case .drillSergeant: return "Drill-Coach (Direkt & Knackig)"
        }
    }

    var shortDescription: String {
        switch self {
        case .cinemaTrailer: return "Tiefe, markante Blockbuster-Stimme mit ruhiger Dramatik."
        case .energeticCoach: return "Energischer Profi-Lauftrainer mit positiver Motivation."
        case .docuNarrator: return "Ruhige, souveräne Dokumentarfilm-Stimme."
        case .runningBuddy: return "Freundlicher, lockerer Trainingspartner an deiner Seite."
        case .studioFemale: return "Sehr klare, natürliche weibliche Studio-Stimme."
        case .calmMindful: return "Warme, entspannte Stimme für lockere Ausdauer-Einheiten."
        case .sportsCommentator: return "Begeisterter Live-Sportkommentator mit Tempo."
        case .drillSergeant: return "Strenger, direkter und knackig-kurzer Fitness-Coach."
        }
    }

    var voiceName: String {
        switch self {
        case .cinemaTrailer: return "Charon"
        case .energeticCoach: return "Fenrir"
        case .docuNarrator: return "Orus"
        case .runningBuddy: return "Puck"
        case .studioFemale: return "Kore"
        case .calmMindful: return "Aoede"
        case .sportsCommentator: return "Zephyr"
        case .drillSergeant: return "Algenib"
        }
    }

    var stylePrompt: String {
        switch self {
        case .cinemaTrailer:
            return "Sprich wie eine tiefe, markante, ruhige deutsche Kinotrailer-Stimme mit leichter Dramatik und sonorem Ton:"
        case .energeticCoach:
            return "Sprich wie ein energischer, professioneller deutscher Lauftrainer, der klar und motivierend anfeuert:"
        case .docuNarrator:
            return "Sprich wie ein ruhiger, tiefer, souveräner deutscher Dokumentarfilm-Sprecher, sachlich und angenehm:"
        case .runningBuddy:
            return "Sprich wie ein lockerer, freundlicher, sympathischer deutscher Trainingspartner beim gemeinsamen Lauf:"
        case .studioFemale:
            return "Sprich wie eine sehr klare, moderne, natürliche deutsche Studio-Sprecherin, präzise und angenehm:"
        case .calmMindful:
            return "Sprich wie eine warme, ruhige, entspannte deutsche Ausdauer-Trainerin mit ausgeglichenem Tempo:"
        case .sportsCommentator:
            return "Sprich wie ein begeisterter, lebendiger deutscher Live-Sportkommentator, dynamisch aber gut verständlich:"
        case .drillSergeant:
            return "Sprich wie ein direkter, knackig-kurzer, fordernder deutscher Fitness-Drill-Coach:"
        }
    }
}

struct VoiceCoachConfig: Codable, Equatable, Sendable {
    var isEnabled: Bool = true
    var voiceEngine: VoiceCoachEngine = .geminiTTS
    var geminiCharacter: GeminiVoiceCharacter = .energeticCoach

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

    // Local iOS Voice & sound
    var voiceIdentifier: String = ""
    var speechRate: Double = 0.52
    var volume: Double = 0.90

    static let `default` = VoiceCoachConfig()

    private enum CodingKeys: String, CodingKey {
        case isEnabled, voiceEngine, geminiCharacter
        case timeIntervalMinutes, distanceIntervalMeters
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
        voiceEngine = try c.decodeIfPresent(VoiceCoachEngine.self, forKey: .voiceEngine) ?? .geminiTTS
        geminiCharacter = try c.decodeIfPresent(GeminiVoiceCharacter.self, forKey: .geminiCharacter) ?? .energeticCoach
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

/// Configurable German hands-free audio coach supporting both:
/// - **Gemini TTS Studio Voices** (8 expressive German character presets via `gemini-2.5-flash-preview-tts`)
/// - **Local iOS `AVSpeechSynthesizer` Voices** (100% offline fallback & selectable quality voices)
@MainActor
final class WorkoutVoiceCoach: NSObject, AVSpeechSynthesizerDelegate, AVAudioPlayerDelegate {
    private static let ttsEndpoint = "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-tts:generateContent"

    private let synthesizer = AVSpeechSynthesizer()
    private var audioPlayer: AVAudioPlayer?
    private var activeTTSTask: Task<Void, Never>?
    private var lastZoneAlertTime: Date = .distantPast
    private var lastDFAAlertTime: Date = .distantPast
    private var lastOffRouteTime: Date = .distantPast
    private enum DFABand {
        case aerobic
        case transition
        case anaerobic
    }
    private var currentDFABand: DFABand = .aerobic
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

    func speak(_ text: String, config: VoiceCoachConfig = .default, timeoutInterval: TimeInterval = 7.0) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        activeTTSTask?.cancel()
        if config.voiceEngine == .geminiTTS, let apiKey = KeychainHelper.loadGeminiAPIKey(), !apiKey.isEmpty {
            activeTTSTask = Task { [weak self] in
                guard let self = self else { return }
                let played = await self.speakWithGeminiTTS(
                    text: trimmed,
                    apiKey: apiKey,
                    config: config,
                    timeoutInterval: timeoutInterval
                )
                if !played && !Task.isCancelled {
                    self.speakLocally(trimmed, config: config)
                }
            }
        } else {
            speakLocally(trimmed, config: config)
        }
    }

    func preview(config: VoiceCoachConfig) async {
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
        activeTTSTask?.cancel()

        if config.voiceEngine == .geminiTTS, let apiKey = KeychainHelper.loadGeminiAPIKey(), !apiKey.isEmpty {
            let played = await speakWithGeminiTTS(text: msg, apiKey: apiKey, config: config)
            if !played {
                speakLocally(msg, config: config)
            }
        } else {
            speakLocally(msg, config: config)
        }
    }

    private func speakLocally(_ text: String, config: VoiceCoachConfig) {
        audioPlayer?.stop()
        audioPlayer = nil

        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .word)
        }
        activateSpokenAudioSession()

        let utterance = AVSpeechUtterance(string: text)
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

    private func speakWithGeminiTTS(
        text: String,
        apiKey: String,
        config: VoiceCoachConfig,
        timeoutInterval: TimeInterval = 7.0
    ) async -> Bool {
        guard let url = URL(string: Self.ttsEndpoint) else { return false }

        let character = config.geminiCharacter
        let prompt = "\(character.stylePrompt)\n\(text)"
        let body: [String: Any] = [
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": prompt]]
                ]
            ],
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": [
                    "voiceConfig": [
                        "prebuiltVoiceConfig": [
                            "voiceName": character.voiceName
                        ]
                    ]
                ]
            ]
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeoutInterval
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        guard let httpBody = try? JSONSerialization.data(withJSONObject: body) else { return false }
        request.httpBody = httpBody

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard !Task.isCancelled else { return false }
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return false
            }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let candidates = json["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]],
                  let inlineData = parts.first(where: { $0["inlineData"] != nil })?["inlineData"] as? [String: Any],
                  let base64 = inlineData["data"] as? String,
                  let rawAudio = Data(base64Encoded: base64),
                  !rawAudio.isEmpty else {
                return false
            }

            let mime = (inlineData["mimeType"] as? String ?? "").lowercased()
            let playableData: Data
            if mime.contains("pcm") || mime.contains("l16") {
                let sampleRate = Self.parseSampleRate(from: mime) ?? 24_000
                playableData = Self.wrapPCMAsWAV(pcmData: rawAudio, sampleRate: sampleRate, channels: 1, bitsPerSample: 16)
            } else {
                playableData = rawAudio
            }

            if synthesizer.isSpeaking {
                synthesizer.stopSpeaking(at: .immediate)
            }
            audioPlayer?.stop()

            activateSpokenAudioSession()
            let player = try AVAudioPlayer(data: playableData)
            player.delegate = self
            player.volume = Float(min(1.0, max(0.15, config.volume)))
            player.prepareToPlay()
            audioPlayer = player
            return player.play()
        } catch {
            return false
        }
    }

    private static func parseSampleRate(from mime: String) -> Int? {
        for token in mime.split(separator: ";") {
            let clean = token.trimmingCharacters(in: .whitespaces).lowercased()
            if clean.hasPrefix("rate=") {
                return Int(clean.dropFirst("rate=".count))
            }
        }
        return nil
    }

    private static func wrapPCMAsWAV(pcmData: Data, sampleRate: Int, channels: Int, bitsPerSample: Int) -> Data {
        let byteRate = sampleRate * channels * (bitsPerSample / 8)
        let blockAlign = channels * (bitsPerSample / 8)
        let dataSize = UInt32(pcmData.count)
        let chunkSize = UInt32(36) + dataSize

        var wav = Data(capacity: 44 + pcmData.count)
        wav.append(contentsOf: "RIFF".utf8)
        wav.appendLE(chunkSize)
        wav.append(contentsOf: "WAVE".utf8)
        wav.append(contentsOf: "fmt ".utf8)
        wav.appendLE(UInt32(16)) // PCM subchunk size
        wav.appendLE(UInt16(1))  // Audio format = PCM
        wav.appendLE(UInt16(channels))
        wav.appendLE(UInt32(sampleRate))
        wav.appendLE(UInt32(byteRate))
        wav.appendLE(UInt16(blockAlign))
        wav.appendLE(UInt16(bitsPerSample))
        wav.append(contentsOf: "data".utf8)
        wav.appendLE(dataSize)
        wav.append(pcmData)
        return wav
    }

    func announcePeriodicUpdate(header: String?, snapshot: VoiceCoachSnapshot, config: VoiceCoachConfig) {
        let message = composeAnnouncement(header: header, snapshot: snapshot, config: config)
        speak(message, config: config)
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
            speak("Puls in \(currentZone.shortName), bitte leicht Tempo drosseln.", config: config, timeoutInterval: 2.5)
        } else if currentZone.rawValue < targetZone.rawValue && targetZone.rawValue >= 3 {
            lastZoneAlertTime = now
            speak("Puls unter Zielzone, Tempo leicht erhöhen.", config: config, timeoutInterval: 2.5)
        }
    }

    func announceDFAThresholdIfNeeded(dfa: Double, config: VoiceCoachConfig) {
        guard config.announceDFAThreshold, dfa.isFinite else { return }
        let hysteresis = 0.04
        let nextBand: DFABand
        switch currentDFABand {
        case .aerobic:
            if dfa < 0.50 {
                nextBand = .anaerobic
            } else if dfa < 0.75 {
                nextBand = .transition
            } else {
                nextBand = .aerobic
            }
        case .transition:
            if dfa < 0.50 {
                nextBand = .anaerobic
            } else if dfa > 0.75 + hysteresis {
                nextBand = .aerobic
            } else {
                nextBand = .transition
            }
        case .anaerobic:
            if dfa > 0.75 + hysteresis {
                nextBand = .aerobic
            } else if dfa > 0.50 + hysteresis {
                nextBand = .transition
            } else {
                nextBand = .anaerobic
            }
        }

        guard nextBand != currentDFABand else { return }
        let now = Date()
        guard now.timeIntervalSince(lastDFAAlertTime) >= 90.0 else { return }

        currentDFABand = nextBand
        if nextBand == .anaerobic {
            lastDFAAlertTime = now
            let dfaStr = String(format: "%.2f", dfa).replacingOccurrences(of: ".", with: ",")
            speak("Hinweis: DFA Alpha 1 bei \(dfaStr), oberhalb der anaeroben Schwelle.", config: config, timeoutInterval: 2.5)
        } else if nextBand == .transition {
            lastDFAAlertTime = now
            let dfaStr = String(format: "%.2f", dfa).replacingOccurrences(of: ".", with: ",")
            speak("Hinweis: DFA Alpha 1 bei \(dfaStr), aerobe Schwelle erreicht.", config: config, timeoutInterval: 2.5)
        }
    }

    func announceInterval(_ label: String, config: VoiceCoachConfig) {
        guard config.announceIntervals else { return }
        speak(label, config: config)
    }

    func announceAutoPause(_ paused: Bool, config: VoiceCoachConfig) {
        guard config.announceAutoPause else { return }
        speak(paused ? "Training pausiert." : "Training fortgesetzt.", config: config, timeoutInterval: 2.5)
    }

    func announceOffRouteIfNeeded(config: VoiceCoachConfig) {
        let now = Date()
        guard now.timeIntervalSince(lastOffRouteTime) >= 35.0 else { return }
        lastOffRouteTime = now
        speak("Hinweis: Du bist abseits der geladenen Route.", config: config, timeoutInterval: 2.5)
    }

    func stop() {
        activeTTSTask?.cancel()
        activeTTSTask = nil
        audioPlayer?.stop()
        audioPlayer = nil
        activeUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        lastZoneAlertTime = .distantPast
        lastDFAAlertTime = .distantPast
        lastOffRouteTime = .distantPast
        currentDFABand = .aerobic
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

    private func activateSpokenAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        isAudioSessionActive = true
    }

    private func deactivateAudioSessionIfNeeded() {
        guard isAudioSessionActive else { return }
        isAudioSessionActive = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Delegates

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            if self.audioPlayer === player {
                self.audioPlayer = nil
                if !self.synthesizer.isSpeaking {
                    self.deactivateAudioSessionIfNeeded()
                }
            }
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            if self.activeUtterance === utterance {
                self.activeUtterance = nil
                if !synthesizer.isSpeaking && self.audioPlayer == nil {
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
                if !synthesizer.isSpeaking && self.audioPlayer == nil {
                    self.deactivateAudioSessionIfNeeded()
                }
            }
        }
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { bytes in
            append(contentsOf: bytes)
        }
    }
}
