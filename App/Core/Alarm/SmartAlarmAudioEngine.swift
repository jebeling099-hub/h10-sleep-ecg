import Foundation
import AVFoundation

enum SmartAlarmSound: String, Codable, CaseIterable, Identifiable, Sendable {
    case gentleChimes
    case morningChord
    case softRain
    case harpArpeggio
    case oceanWaves
    case singingBowl
    case morningBirds
    case warmPiano

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .gentleChimes: return "Sanfte Glocken"
        case .morningChord: return "Morgensonne"
        case .softRain: return "Ruhiges Rauschen"
        case .harpArpeggio: return "Harfen-Arpeggio"
        case .oceanWaves: return "Meeresrauschen"
        case .singingBowl: return "Klangschale"
        case .morningBirds: return "Morgenvögel"
        case .warmPiano: return "Sanftes Piano"
        }
    }

    var iconName: String {
        switch self {
        case .gentleChimes: return "bell.and.waves.left.and.right"
        case .morningChord: return "sun.horizon.fill"
        case .softRain: return "cloud.drizzle.fill"
        case .harpArpeggio: return "music.quarternote.3"
        case .oceanWaves: return "water.waves"
        case .singingBowl: return "circle.dotted.and.circle"
        case .morningBirds: return "bird.fill"
        case .warmPiano: return "pianokeys"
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
    /// Duration of the light sunrise ramp in minutes (1, 3, 5, 10, 15).
    var lightRampMinutes: Int = 5
    /// Percentage of light sunrise progress (0, 40, 60, 80, 100) before alarm audio starts fading in.
    var soundDelayPercent: Int = 60
    /// Fade-in duration in seconds (60, 120, 180, 300).
    var fadeInSeconds: Int = 120
    /// Maximum alarm audio gain (0.20...1.00), independent of system hardware volume.
    var maxAlarmVolume: Double = 0.65
    /// Gradual warm sunrise glow + screen brightness / external lamp ramp in nightstand mode.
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
        case windowMinutes, sound, lightRampMinutes, soundDelayPercent
        case fadeInSeconds, maxAlarmVolume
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
        lightRampMinutes = try c.decodeIfPresent(Int.self, forKey: .lightRampMinutes) ?? 5
        soundDelayPercent = try c.decodeIfPresent(Int.self, forKey: .soundDelayPercent) ?? 60
        fadeInSeconds = try c.decodeIfPresent(Int.self, forKey: .fadeInSeconds) ?? 120
        maxAlarmVolume = try c.decodeIfPresent(Double.self, forKey: .maxAlarmVolume) ?? 0.65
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
    /// Called when audio interruption recovery fails or exhausts retries so `AppEngine` can re-arm backup notifications.
    var onAudioFailure: (() -> Void)?
    private static let chimeFreqs: [Double] = [523.25, 659.25, 783.99, 987.77, 1174.66] // C5, E5, G5, B5, D6

    private var engine: AVAudioEngine?
    private var sourceNode: AVAudioSourceNode?
    private var previewTask: Task<Void, Never>?
    private var recoveryTask: Task<Void, Never>?
    private var recoveryTimestamps: [Date] = []
    private var notificationObservers: [NSObjectProtocol] = []
    private var activeAlarmParams: (sound: SmartAlarmSound, fadeInSeconds: Double, maxGain: Double)?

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

    deinit {
        for token in notificationObservers {
            NotificationCenter.default.removeObserver(token)
        }
    }

    @discardableResult
    func startAlarm(sound: SmartAlarmSound, fadeInSeconds: Int, maxVolume: Double = 0.65) -> Bool {
        stop()
        let fade = Double(max(5, fadeInSeconds))
        let gain = min(1.0, max(0.15, maxVolume))
        activeAlarmParams = (sound: sound, fadeInSeconds: fade, maxGain: gain)
        installAudioObservers()
        let started = startSynth(sound: sound, fadeInSeconds: fade, maxGain: gain, isPreview: false, resumeSampleIndex: 0)
        if !started {
            removeAudioObservers()
            activeAlarmParams = nil
        }
        return started
    }

    func preview(sound: SmartAlarmSound) {
        stop()
        _ = startSynth(sound: sound, fadeInSeconds: 0.8, maxGain: 0.55, isPreview: true, resumeSampleIndex: 0)
        previewTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.stop()
        }
    }

    func stop() {
        previewTask?.cancel()
        previewTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        recoveryTimestamps.removeAll()
        activeAlarmParams = nil
        removeAudioObservers()
        teardownEngine(deactivateSession: true)
    }

    private func teardownEngine(deactivateSession: Bool) {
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
        if hadEngine && deactivateSession {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func installAudioObservers() {
        removeAudioObservers()
        let center = NotificationCenter.default

        let interruption = center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let typeRaw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = typeRaw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            Task { @MainActor [weak self] in
                guard let self = self, self.activeAlarmParams != nil else { return }
                if type == .ended {
                    self.recoverAlarmAudioAfterInterruption()
                }
            }
        }

        let routeChange = center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.activeAlarmParams != nil else { return }
                if !self.isPlaying {
                    self.recoverAlarmAudioAfterInterruption()
                }
            }
        }

        let configChange = center.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.activeAlarmParams != nil else { return }
                self.recoverAlarmAudioAfterInterruption()
            }
        }

        notificationObservers = [interruption, routeChange, configChange]
    }

    private func removeAudioObservers() {
        let center = NotificationCenter.default
        for token in notificationObservers {
            center.removeObserver(token)
        }
        notificationObservers.removeAll()
    }

    private func recoverAlarmAudioAfterInterruption() {
        guard activeAlarmParams != nil else { return }
        let now = Date()
        recoveryTimestamps.removeAll { now.timeIntervalSince($0) > 10.0 }
        guard recoveryTimestamps.count < 3 else {
            onAudioFailure?()
            return
        }
        recoveryTimestamps.append(now)

        let attempt = recoveryTimestamps.count
        let backoffNs = UInt64(250_000_000 * (1 << (attempt - 1))) // 0.25 s, 0.5 s, 1.0 s

        recoveryTask?.cancel()
        recoveryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: backoffNs)
            guard !Task.isCancelled, let self = self, let params = self.activeAlarmParams else { return }
            let savedIndex = self.synthState?.sampleIndex ?? 0
            self.teardownEngine(deactivateSession: false)
            let restarted = self.startSynth(
                sound: params.sound,
                fadeInSeconds: params.fadeInSeconds,
                maxGain: params.maxGain,
                isPreview: false,
                resumeSampleIndex: savedIndex
            )
            if !restarted {
                self.onAudioFailure?()
            }
        }
    }

    @discardableResult
    private func startSynth(
        sound: SmartAlarmSound,
        fadeInSeconds: Double,
        maxGain: Double,
        isPreview: Bool,
        resumeSampleIndex: UInt64
    ) -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            // Continue best-effort; if audioEngine.start() also fails we return false cleanly
        }

        let audioEngine = AVAudioEngine()
        let outputFormat = audioEngine.outputNode.inputFormat(forBus: 0)
        let sampleRate = outputFormat.sampleRate > 8_000 ? outputFormat.sampleRate : 44_100.0
        guard let renderFormat = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
            return false
        }

        let state = SynthState()
        state.sampleIndex = resumeSampleIndex
        state.sampleRate = sampleRate
        state.sound = sound
        state.fadeInSeconds = fadeInSeconds
        state.maxGain = maxGain
        state.isPreview = isPreview
        self.synthState = state

        let freqs = Self.chimeFreqs
        let harpFreqs: [Double] = [293.66, 369.99, 440.00, 493.88, 587.33, 739.99] // D4, F#4, A4, B4, D5, F#5
        let pianoChords: [[Double]] = [
            [174.61, 220.00, 261.63, 329.63], // Fmaj7
            [130.81, 196.00, 246.94, 329.63], // Cmaj7
            [220.00, 261.63, 329.63, 392.00], // Am7
            [196.00, 246.94, 293.66, 329.63]  // G6
        ]
        let node = AVAudioSourceNode { _, _, frameCount, audioBufferList -> OSStatus in
            let ablPointer = UnsafeMutableAudioBufferListPointer(audioBufferList)
            let sr = state.sampleRate
            let fadeSec = max(0.5, state.fadeInSeconds)
            let maxG = state.maxGain

            for frame in 0..<Int(frameCount) {
                let t = Double(state.sampleIndex) / sr
                state.sampleIndex &+= 1

                // Perceptually linear dB fade-in from -48 dB (~0.004) to 0 dB (1.0)
                let linearFade = min(1.0, t / fadeSec)
                let dbGain: Double = state.isPreview
                    ? min(1.0, t / 0.8)
                    : pow(10.0, (-48.0 * (1.0 - linearFade)) / 20.0)
                var env = dbGain * maxG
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

                case .harpArpeggio:
                    let stepDur = 0.58
                    let cycleLen = harpFreqs.count * 2 - 2
                    let step = Int(floor(t / stepDur)) % cycleLen
                    let noteIdx = step < harpFreqs.count ? step : (cycleLen - step)
                    let localT = t - floor(t / stepDur) * stepDur
                    let f = harpFreqs[noteIdx]
                    let attack = min(1.0, localT / 0.012)
                    let decay = exp(-localT * 3.0)
                    let pluck = sin(2.0 * .pi * f * localT) * 0.65
                        + sin(2.0 * .pi * (f * 2.0) * localT) * 0.25 * exp(-localT * 5.0)
                        + sin(2.0 * .pi * (f * 3.0) * localT) * 0.10 * exp(-localT * 8.0)
                    rawSample = pluck * attack * decay

                case .oceanWaves:
                    state.rngState = state.rngState &* 6364136223846793005 &+ 1442695040888963407
                    let white = (Double(state.rngState >> 33) / Double(UInt32.max >> 1)) * 2.0 - 1.0
                    let swell = 0.5 + 0.5 * sin(2.0 * .pi * 0.085 * t - .pi / 2.0)
                    let alpha = 0.03 + 0.09 * swell
                    state.lpState = state.lpState * (1.0 - alpha) + white * alpha
                    let amp = 0.25 + 0.75 * pow(swell, 1.4)
                    rawSample = state.lpState * 4.0 * amp

                case .singingBowl:
                    let cycleDur = 6.0
                    let localT = t - floor(t / cycleDur) * cycleDur
                    let attack = min(1.0, localT / 0.04)
                    let decay = exp(-localT * 0.45)
                    let bowl = sin(2.0 * .pi * 216.0 * localT) * 0.48
                        + sin(2.0 * .pi * 218.2 * localT) * 0.22
                        + sin(2.0 * .pi * 594.0 * localT) * 0.20 * exp(-localT * 0.8)
                        + sin(2.0 * .pi * 1188.0 * localT) * 0.10 * exp(-localT * 1.4)
                    rawSample = bowl * attack * decay

                case .morningBirds:
                    state.rngState = state.rngState &* 6364136223846793005 &+ 1442695040888963407
                    let white = (Double(state.rngState >> 33) / Double(UInt32.max >> 1)) * 2.0 - 1.0
                    state.lpState = state.lpState * 0.97 + white * 0.03
                    let breeze = state.lpState * 1.4
                    let phraseDur = 2.8
                    let phraseIdx = Int(floor(t / phraseDur))
                    let pt = t - floor(t / phraseDur) * phraseDur
                    var bird = 0.0
                    if pt < 0.75 {
                        let chirpIdx = Int(floor(pt / 0.25))
                        let ct = pt - Double(chirpIdx) * 0.25
                        if ct < 0.16 {
                            let baseFreq = 2100.0 + Double((phraseIdx + chirpIdx * 2) % 4) * 280.0
                            let sweep = baseFreq + 420.0 * sin(2.0 * .pi * 7.5 * ct)
                            let envB = sin(.pi * (ct / 0.16))
                            bird = sin(2.0 * .pi * sweep * ct) * envB * 0.22
                        }
                    }
                    rawSample = breeze + bird

                case .warmPiano:
                    let chordDur = 3.2
                    let chordIdx = Int(floor(t / chordDur)) % pianoChords.count
                    let localT = t - floor(t / chordDur) * chordDur
                    let attack = min(1.0, localT / 0.035)
                    let decay = exp(-localT * 0.65)
                    let notes = pianoChords[chordIdx]
                    var sum = 0.0
                    for (idx, f) in notes.enumerated() {
                        let weight = idx == 0 ? 0.34 : (0.24 - Double(idx) * 0.03)
                        sum += (sin(2.0 * .pi * f * localT) + 0.18 * sin(2.0 * .pi * (f * 2.0) * localT) * exp(-localT * 1.5)) * weight
                    }
                    rawSample = sum * attack * decay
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
            return audioEngine.isRunning
        } catch {
            audioEngine.stop()
            self.synthState = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            return false
        }
    }
}
