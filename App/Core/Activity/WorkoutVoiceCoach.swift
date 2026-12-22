import Foundation
import AVFoundation
import H10Analysis

/// German hands-free audio coach (`AVSpeechSynthesizer` with `.duckOthers`)
/// for 1 km split announcements, target HR-zone alerts, auto-pause, and interval transitions.
@MainActor
final class WorkoutVoiceCoach: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var lastZoneAlertTime: Date = .distantPast
    private var lastOffRouteTime: Date = .distantPast
    private var activeUtterance: AVSpeechUtterance?
    private var isAudioSessionActive: Bool = false

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func speak(_ text: String) {
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .word)
        }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        isAudioSessionActive = true

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "de-DE")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.02
        utterance.volume = 0.95
        activeUtterance = utterance
        synthesizer.speak(utterance)
    }

    func announceKilometer(km: Int, paceSecPerKm: Double, avgHR: Int?, zone: HeartRateZone?) {
        var msg: String
        if paceSecPerKm.isFinite && paceSecPerKm >= 60.0 && paceSecPerKm <= 2400.0 {
            let totalSec = Int(paceSecPerKm.rounded())
            let mins = totalSec / 60
            let secs = totalSec % 60
            msg = "Kilometer \(km) in \(mins) Minuten \(secs)."
        } else {
            msg = "Kilometer \(km) erreicht."
        }
        if let hr = avgHR {
            msg += " Puls \(hr)"
            if let z = zone {
                msg += ", \(z.shortName)."
            } else {
                msg += "."
            }
        }
        speak(msg)
    }

    func announceZoneAlertIfNeeded(currentZone: HeartRateZone, targetZone: HeartRateZone) {
        let now = Date()
        guard now.timeIntervalSince(lastZoneAlertTime) >= 45.0 else { return }
        if currentZone.rawValue > targetZone.rawValue {
            lastZoneAlertTime = now
            speak("Puls in \(currentZone.shortName), bitte leicht Tempo drosseln.")
        } else if currentZone.rawValue < targetZone.rawValue && targetZone.rawValue >= 3 {
            lastZoneAlertTime = now
            speak("Puls unter Zielzone, Tempo leicht erhöhen.")
        }
    }

    func announceInterval(_ label: String) {
        speak(label)
    }

    func announceAutoPause(_ paused: Bool) {
        speak(paused ? "Training pausiert." : "Training fortgesetzt.")
    }

    func announceOffRouteIfNeeded() {
        let now = Date()
        guard now.timeIntervalSince(lastOffRouteTime) >= 35.0 else { return }
        lastOffRouteTime = now
        speak("Hinweis: Du bist abseits der geladenen Route.")
    }

    func stop() {
        activeUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        lastZoneAlertTime = .distantPast
        lastOffRouteTime = .distantPast
        deactivateAudioSessionIfNeeded()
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
