import Foundation
import AVFoundation

enum SmartAlarmSound: String, Codable, CaseIterable, Identifiable, Sendable {
    case gentleChimes
    case morningChord
    case softRain

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gentleChimes: return "Sanfte Glocken"
        case .morningChord: return "Morgensonne"
        case .softRain: return "Ruhiges Rauschen"
        }
    }

    var iconName: String {
        switch self {
        case .gentleChimes: return "bell.and.waves.left.and.right"
        case .morningChord: return "sun.horizon.fill"
        case .softRain: return "cloud.drizzle.fill"
        }
    }
}

struct SmartAlarmConfig: Codable, Equatable, Sendable {
    var isEnabled: Bool = false
    var targetHour: Int = 7
    var targetMinute: Int = 0
    /// Separate weekend (Sat/Sun) wake schedule.
    var weekendScheduleEnabled: Bool = false
    var weekendHour: Int = 8
    var weekendMinute: Int = 30
    /// Wake window before target time in minutes (15, 20, 30, 45).
    var windowMinutes: Int = 30
    var sound: SmartAlarmSound = .gentleChimes
    /// Fade-in duration in seconds (30, 60, 90).
    var fadeInSeconds: Int = 60
    /// Gradual warm sunrise glow + screen brightness ramp (0% -> 95%) in nightstand mode.
    var sunriseEnabled: Bool = true
    /// Automatically open Nightstand mode when starting sleep.
    var autoOpenNightstand: Bool = false
    /// Smart snooze monitors H10 HR and wakes early if HR drops back into deep sleep.
    var smartSnoozeEnabled: Bool = true
    var snoozeMinutes: Int = 7

    static let `default` = SmartAlarmConfig()

    private enum CodingKeys: String, CodingKey {
        case isEnabled, targetHour, targetMinute
        case weekendScheduleEnabled, weekendHour, weekendMinute
        case windowMinutes, sound, fadeInSeconds
        case sunriseEnabled, autoOpenNightstand
        case smartSnoozeEnabled, snoozeMinutes
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? false
        targetHour = try c.decodeIfPresent(Int.self, forKey: .targetHour) ?? 7
        targetMinute = try c.decodeIfPresent(Int.self, forKey: .targetMinute) ?? 0
        weekendScheduleEnabled = try c.decodeIfPresent(Bool.self, forKey: .weekendScheduleEnabled) ?? false
        weekendHour = try c.decodeIfPresent(Int.self, forKey: .weekendHour) ?? 8
        weekendMinute = try c.decodeIfPresent(Int.self, forKey: .weekendMinute) ?? 30
        windowMinutes = try c.decodeIfPresent(Int.self, forKey: .windowMinutes) ?? 30
        sound = try c.decodeIfPresent(SmartAlarmSound.self, forKey: .sound) ?? .gentleChimes
        fadeInSeconds = try c.decodeIfPresent(Int.self, forKey: .fadeInSeconds) ?? 60
        sunriseEnabled = try c.decodeIfPresent(Bool.self, forKey: .sunriseEnabled) ?? true
        autoOpenNightstand = try c.decodeIfPresent(Bool.self, forKey: .autoOpenNightstand) ?? false
        smartSnoozeEnabled = try c.decodeIfPresent(Bool.self, forKey: .smartSnoozeEnabled) ?? true
        snoozeMinutes = try c.decodeIfPresent(Int.self, forKey: .snoozeMinutes) ?? 7
    }
}

/// Real-time synthesized gentle alarm audio engine with smooth fade-in and playback category
/// (plays reliably even when the silent switch is enabled).
@MainActor
final class SmartAlarmAudioEngine {
    private static let chimeFreqs: [Double] = [523.25, 659.25, 783.99, 987.77, 1174.66] // C5, E5, G5, B5, D6

    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var previewTask: Task<Void, Never>?

    private final class SynthState {
        var sampleIndex: UInt64 = 0
        var sampleRate: Double = 44_100.0
        var sound: SmartAlarmSound = .gentleChimes
        var fadeInSeconds: Double = 60.0
        var maxGain: Double = 0.85
        var isPreview: Bool = false
        var lpState: Double = 0.0
        var rngState: UInt64 = 0x1234_5678_9ABC_DEF0
    }

    private var synthState: SynthState?

    var isPlaying: Bool {
        engine?.isRunning == true
    }

    func startAlarm(sound: SmartAlarmSound, fadeInSeconds: Int) {
        stop()
        startSynth(sound: sound, fadeInSeconds: Double(max(5, fadeInSeconds)), maxGain: 0.90, isPreview: false)
    }

    func preview(sound: SmartAlarmSound) {
        stop()
        startSynth(sound: sound, fadeInSeconds: 1.2, maxGain: 0.55, isPreview: true)
        previewTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        previewTask?.cancel()
        previewTask = nil
        let hadEngine = (engine != nil)
        if let engine = engine {
            engine.stop()
            if let node = sourceNode {
                engine.detach(node)
            }
        }
        sourceNode = nil
        engine = nil
        synthState = nil
        if hadEngine {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func startSynth(sound: SmartAlarmSound, fadeInSeconds: Double, maxGain: Double, isPreview: Bool) {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            // Continue best-effort even if audio session activation reports a transient error
        }

        let audioEngine = AVAudioEngine()
        let outputFormat = audioEngine.outputNode.inputFormat(forBus: 0)
        let sampleRate = outputFormat.sampleRate > 8_000 ? outputFormat.sampleRate : 44_100.0
        guard let renderFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return
        }

        let state = SynthState()
        state.sampleRate = sampleRate
        state.sound = sound
        state.fadeInSeconds = fadeInSeconds
        state.maxGain = maxGain
        state.isPreview = isPreview
        self.synthState = state

        let freqs = Self.chimeFreqs
        let node = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let sr = state.sampleRate
            let fadeSec = max(0.5, state.fadeInSeconds)
            let maxG = state.maxGain

            for frame in 0..<Int(frameCount) {
                let t = Double(state.sampleIndex) / sr
                state.sampleIndex &+= 1

                // Smooth quadratic fade-in from 6% to 100%
                let linearFade = min(1.0, t / fadeSec)
                var env = (0.06 + 0.94 * linearFade * linearFade) * maxG
                if state.isPreview && t > 3.2 {
                    env *= max(0.0, (4.0 - t) / 0.8)
                }

                let rawSample: Double
                switch state.sound {
                case .gentleChimes:
                    let stepDur = 1.65
                    let noteIdx = Int(floor(t / stepDur)) % freqs.count
                    let localT = t - floor(t / stepDur) * stepDur
                    let attack = min(1.0, localT / 0.025)
                    let decay = exp(-localT * 2.1)
                    let f = freqs[noteIdx]
                    let tone = sin(2.0 * .pi * f * localT) * 0.70
                        + sin(2.0 * .pi * (f * 2.0) * localT) * 0.20 * exp(-localT * 3.5)
                        + sin(2.0 * .pi * (f * 0.5) * localT) * 0.10
                    rawSample = tone * attack * decay

                case .morningChord:
                    // Warm breathing Cmaj9 pad (C4, E4, G4, B4, D5)
                    let breath = 0.65 + 0.35 * sin(2.0 * .pi * 0.18 * t)
                    let chord = (sin(2.0 * .pi * 261.63 * t) * 0.30
                        + sin(2.0 * .pi * 329.63 * t) * 0.24
                        + sin(2.0 * .pi * 392.00 * t) * 0.20
                        + sin(2.0 * .pi * 493.88 * t) * 0.14
                        + sin(2.0 * .pi * 587.33 * t) * 0.12)
                    rawSample = chord * breath

                case .softRain:
                    // LCG white noise in [-1.0, +1.0] -> soft low-pass brown/pink rain with slow wave swell
                    state.rngState = state.rngState &* 6364136223846793005 &+ 1442695040888963407
                    let white = (Double(state.rngState >> 33) / Double(UInt32.max >> 1)) * 2.0 - 1.0
                    state.lpState = state.lpState * 0.94 + white * 0.06
                    let wave = 0.72 + 0.28 * sin(2.0 * .pi * 0.12 * t)
                    let hum = sin(2.0 * .pi * 220.0 * t) * 0.05
                    rawSample = (state.lpState * 3.2 * wave) + hum
                }

                let sampleFloat = Float(max(-0.98, min(0.98, rawSample * env)))
                for buffer in ablPointer {
                    if let mData = buffer.mData {
                        let ptr = mData.assumingMemoryBound(to: Float.self)
                        ptr[frame] = sampleFloat
                    }
                }
            }
            return noErr
        }

        audioEngine.attach(node)
        audioEngine.connect(node, to: audioEngine.mainMixerNode, format: renderFormat)

        do {
            try audioEngine.start()
            self.engine = audioEngine
            self.sourceNode = node
        } catch {
            audioEngine.stop()
            self.synthState = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
