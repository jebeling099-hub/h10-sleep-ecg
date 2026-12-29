// Shared data contract between BLE layer, analysis and UI.
// OWNER: coordinator. Do NOT change existing signatures without updating docs/ARCHITECTURE.md.
// Additive changes (new fields with default values, new helpers) are allowed.

import Foundation

/// Seconds since 1970-01-01 UTC (same as `Date().timeIntervalSince1970`).
public typealias Timestamp = Double

// MARK: - Raw input

public struct ECGSample: Sendable, Codable, Equatable {
    public var t: Timestamp
    /// Microvolts as delivered by the Polar H10 (130 Hz).
    public var uV: Int32
    public init(t: Timestamp, uV: Int32) { self.t = t; self.uV = uV }
}

public struct ACCSample: Sendable, Codable, Equatable {
    public var t: Timestamp
    /// milli-g
    public var x: Int32
    public var y: Int32
    public var z: Int32
    public init(t: Timestamp, x: Int32, y: Int32, z: Int32) { self.t = t; self.x = x; self.y = y; self.z = z }
}

public struct RRInterval: Sendable, Codable, Equatable {
    /// Time of the beat that ENDS the interval.
    public var t: Timestamp
    public var ms: Double
    public init(t: Timestamp, ms: Double) { self.t = t; self.ms = ms }
}

// MARK: - Beats & signal

public enum BeatClass: String, Sendable, Codable {
    case normal, ves, sves, artifact, unknown
}

public struct Beat: Sendable, Codable, Equatable {
    /// Time of the R peak.
    public var t: Timestamp
    /// RR interval preceding this beat in ms (nil for the first beat).
    public var rrMs: Double?
    public var amplitudeUV: Int32
    public var cls: BeatClass
    public init(t: Timestamp, rrMs: Double?, amplitudeUV: Int32, cls: BeatClass) {
        self.t = t; self.rrMs = rrMs; self.amplitudeUV = amplitudeUV; self.cls = cls
    }
}

public enum SignalQuality: String, Sendable, Codable {
    case good, fair, poor, noContact

    public var displayName: String {
        switch self {
        case .good: return "Gut"
        case .fair: return "Mittel"
        case .poor: return "Schlecht"
        case .noContact: return "Kein Hautkontakt"
        }
    }
}

// MARK: - Rhythm events

public enum RhythmEventType: String, Sendable, Codable, CaseIterable {
    case ves            // ventrikuläre Extrasystole
    case sves           // supraventrikuläre Extrasystole
    case vesCouplet     // zwei VES in Folge
    case bigeminy
    case trigeminy
    case afibSuspected  // Vorhofflimmern-Verdacht
    case bradycardia
    case tachycardia
    case pause

    public var displayName: String {
        switch self {
        case .ves: return "VES"
        case .sves: return "SVES"
        case .vesCouplet: return "VES-Couplet"
        case .bigeminy: return "Bigeminus"
        case .trigeminy: return "Trigeminus"
        case .afibSuspected: return "Vorhofflimmern-Verdacht"
        case .bradycardia: return "Bradykardie"
        case .tachycardia: return "Tachykardie"
        case .pause: return "Pause"
        }
    }

    public var explanation: String {
        switch self {
        case .ves: return "Ventrikuläre Extrasystole: verfrühter Schlag mit veränderter QRS-Form und meist kompensatorischer Pause."
        case .sves: return "Supraventrikuläre Extrasystole: verfrühter Schlag mit normaler QRS-Form."
        case .vesCouplet: return "Zwei ventrikuläre Extrasystolen direkt hintereinander."
        case .bigeminy: return "Jeder zweite Schlag ist eine Extrasystole."
        case .trigeminy: return "Jeder dritte Schlag ist eine Extrasystole."
        case .afibSuspected: return "Über mehrere Minuten stark unregelmäßige RR-Intervalle – Hinweis auf Vorhofflimmern. Keine Diagnose."
        case .bradycardia: return "Herzfrequenz unter der eingestellten Grenze."
        case .tachycardia: return "Herzfrequenz über der eingestellten Grenze."
        case .pause: return "Ungewöhnlich lange Zeit zwischen zwei Herzschlägen."
        }
    }
}

public struct ECGSnippet: Sendable, Codable, Equatable {
    public var start: Timestamp
    public var sampleRate: Double
    public var samplesUV: [Int32]
    /// Beats inside the snippet (for markers).
    public var beats: [Beat]
    public init(start: Timestamp, sampleRate: Double, samplesUV: [Int32], beats: [Beat]) {
        self.start = start; self.sampleRate = sampleRate; self.samplesUV = samplesUV; self.beats = beats
    }
}

public struct RhythmEvent: Sendable, Codable, Identifiable, Equatable {
    public var id: UUID
    public var type: RhythmEventType
    public var start: Timestamp
    public var end: Timestamp
    public var heartRate: Double?
    /// Short German description, e.g. "VES bei 62 bpm, Kopplungsintervall 480 ms".
    public var detail: String
    public var snippet: ECGSnippet?
    public init(id: UUID = UUID(), type: RhythmEventType, start: Timestamp, end: Timestamp,
                heartRate: Double?, detail: String, snippet: ECGSnippet?) {
        self.id = id; self.type = type; self.start = start; self.end = end
        self.heartRate = heartRate; self.detail = detail; self.snippet = snippet
    }
}

// MARK: - HRV

public struct HRVMetrics: Sendable, Codable, Equatable {
    public var t: Timestamp
    public var meanHR: Double?
    /// RMSSD over the last 60 s (ms), ectopic/artifact beats excluded.
    public var rmssd60: Double?
    /// RMSSD over the last 300 s (ms).
    public var rmssd300: Double?
    /// SDNN over the last 300 s (ms).
    public var sdnn300: Double?
    /// pNN50 over the last 300 s (0...100 %).
    public var pnn50: Double?
    /// Number of clean NN intervals in the 300 s window.
    public var beatCount: Int
    public init(t: Timestamp, meanHR: Double?, rmssd60: Double?, rmssd300: Double?,
                sdnn300: Double?, pnn50: Double?, beatCount: Int) {
        self.t = t; self.meanHR = meanHR; self.rmssd60 = rmssd60; self.rmssd300 = rmssd300
        self.sdnn300 = sdnn300; self.pnn50 = pnn50; self.beatCount = beatCount
    }
}

// MARK: - Sleep

public enum EpochSource: String, Sendable, Codable { case stream, backupRR }

public enum SleepPosition: String, Sendable, Codable, CaseIterable, Identifiable {
    case back
    case leftSide
    case rightSide
    case stomach
    case upright

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .back: return "Rücken"
        case .leftSide: return "Links"
        case .rightSide: return "Rechts"
        case .stomach: return "Bauch"
        case .upright: return "Aufrecht"
        }
    }

    public var iconName: String {
        switch self {
        case .back: return "bed.double.fill"
        case .leftSide: return "arrow.turn.down.left"
        case .rightSide: return "arrow.turn.down.right"
        case .stomach: return "figure.cooldown"
        case .upright: return "figure.stand"
        }
    }
}

public struct EpochSummary: Sendable, Codable, Equatable {
    public var start: Timestamp
    public var duration: Double            // seconds, normally 30
    public var meanHR: Double?
    public var minHR: Double?
    public var rmssd: Double?
    /// Movement intensity from accelerometer (arbitrary units, 0 = still). nil if no ACC.
    public var activity: Double?
    /// Breaths per minute. nil if unknown.
    public var respirationRate: Double?
    public var vesCount: Int
    public var svesCount: Int
    /// 0...1 fraction of the epoch that was noise / no contact.
    public var artifactFraction: Double
    public var source: EpochSource
    /// Estimated chest sleeping posture from Polar H10 3-axis accelerometer (nil when ACC absent).
    public var sleepPosition: SleepPosition?

    public init(start: Timestamp, duration: Double = 30, meanHR: Double?, minHR: Double?, rmssd: Double?,
                activity: Double?, respirationRate: Double?, vesCount: Int, svesCount: Int,
                artifactFraction: Double, source: EpochSource, sleepPosition: SleepPosition? = nil) {
        self.start = start; self.duration = duration; self.meanHR = meanHR; self.minHR = minHR
        self.rmssd = rmssd; self.activity = activity; self.respirationRate = respirationRate
        self.vesCount = vesCount; self.svesCount = svesCount
        self.artifactFraction = artifactFraction; self.source = source
        self.sleepPosition = sleepPosition
    }
}

public enum SleepStage: String, Sendable, Codable, CaseIterable {
    case awake, light, deep, rem
    public var displayName: String {
        switch self {
        case .awake: return "Wach"
        case .light: return "Leicht"
        case .deep: return "Tief"
        case .rem: return "REM"
        }
    }
}

public struct ScoreComponent: Sendable, Codable, Equatable, Identifiable {
    public var id: String { name }
    public var name: String      // German, e.g. "Schlafdauer"
    public var points: Int
    public var maxPoints: Int
    public init(name: String, points: Int, maxPoints: Int) {
        self.name = name; self.points = points; self.maxPoints = maxPoints
    }
}

public struct SleepAnalysisResult: Sendable, Codable, Equatable {
    public var sleepOnset: Timestamp?
    public var wakeTime: Timestamp?
    public var totalSleepMinutes: Double
    /// 0...1
    public var sleepEfficiency: Double
    /// One stage per input epoch (same order / count).
    public var stages: [SleepStage]
    public var awakeMinutes: Double
    public var lightMinutes: Double
    public var deepMinutes: Double
    public var remMinutes: Double
    public var restingHR: Double?
    public var avgRMSSD: Double?
    public var avgRespirationRate: Double?
    public var vesCount: Int
    public var svesCount: Int
    /// 0...100
    public var score: Int
    public var scoreComponents: [ScoreComponent]
    /// Optional calibrated per-epoch posterior confidence (`0.0 ... 1.0`) aligned 1:1 with `stages`.
    public var stageConfidences: [Double]?
    /// Optional mean model confidence (`0.0 ... 1.0`) across the night.
    public var overallConfidence: Double?
    public init(sleepOnset: Timestamp?, wakeTime: Timestamp?, totalSleepMinutes: Double, sleepEfficiency: Double,
                stages: [SleepStage], awakeMinutes: Double, lightMinutes: Double, deepMinutes: Double,
                remMinutes: Double, restingHR: Double?, avgRMSSD: Double?, avgRespirationRate: Double?,
                vesCount: Int, svesCount: Int, score: Int, scoreComponents: [ScoreComponent],
                stageConfidences: [Double]? = nil, overallConfidence: Double? = nil) {
        self.sleepOnset = sleepOnset; self.wakeTime = wakeTime; self.totalSleepMinutes = totalSleepMinutes
        self.sleepEfficiency = sleepEfficiency; self.stages = stages; self.awakeMinutes = awakeMinutes
        self.lightMinutes = lightMinutes; self.deepMinutes = deepMinutes; self.remMinutes = remMinutes
        self.restingHR = restingHR; self.avgRMSSD = avgRMSSD; self.avgRespirationRate = avgRespirationRate
        self.vesCount = vesCount; self.svesCount = svesCount; self.score = score; self.scoreComponents = scoreComponents
        self.stageConfidences = stageConfidences
        self.overallConfidence = overallConfidence
    }
}

// MARK: - Config

public struct AnalyzerConfig: Sendable, Codable, Equatable {
    public var ecgSampleRate: Double = 130
    public var accSampleRate: Double = 25
    public var bradycardiaBPM: Double = 40
    public var tachycardiaBPM: Double = 120
    /// Minimum duration a brady/tachy condition must persist before an event is emitted.
    public var rateEventMinSeconds: Double = 30
    public var pauseSeconds: Double = 2.5
    public var afibWindowSeconds: Double = 120
    public var snippetPreSeconds: Double = 5
    public var snippetPostSeconds: Double = 5
    public var epochSeconds: Double = 30
    /// 0.0 (ausgewogen) ... 0.65 (konservativ, Standard) ... 1.0 (maximal streng).
    public var detectionStrictness: Double = 0.65
    public init() {}
    public static let `default` = AnalyzerConfig()

    // Backward-compatible decoding when older UserDefaults JSON lacks `detectionStrictness`.
    private enum CodingKeys: String, CodingKey {
        case ecgSampleRate, accSampleRate, bradycardiaBPM, tachycardiaBPM
        case rateEventMinSeconds, pauseSeconds, afibWindowSeconds
        case snippetPreSeconds, snippetPostSeconds, epochSeconds, detectionStrictness
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ecgSampleRate = try c.decodeIfPresent(Double.self, forKey: .ecgSampleRate) ?? 130
        accSampleRate = try c.decodeIfPresent(Double.self, forKey: .accSampleRate) ?? 25
        bradycardiaBPM = try c.decodeIfPresent(Double.self, forKey: .bradycardiaBPM) ?? 40
        tachycardiaBPM = try c.decodeIfPresent(Double.self, forKey: .tachycardiaBPM) ?? 120
        rateEventMinSeconds = try c.decodeIfPresent(Double.self, forKey: .rateEventMinSeconds) ?? 30
        pauseSeconds = try c.decodeIfPresent(Double.self, forKey: .pauseSeconds) ?? 2.5
        afibWindowSeconds = try c.decodeIfPresent(Double.self, forKey: .afibWindowSeconds) ?? 120
        snippetPreSeconds = try c.decodeIfPresent(Double.self, forKey: .snippetPreSeconds) ?? 5
        snippetPostSeconds = try c.decodeIfPresent(Double.self, forKey: .snippetPostSeconds) ?? 5
        epochSeconds = try c.decodeIfPresent(Double.self, forKey: .epochSeconds) ?? 30
        let rawStrict = try c.decodeIfPresent(Double.self, forKey: .detectionStrictness) ?? 0.65
        detectionStrictness = min(1.0, max(0.0, rawStrict))
    }
}

// MARK: - Activity

public enum ActivityType: String, Sendable, Codable, CaseIterable, Identifiable {
    case running
    case cycling
    case indoorCycling
    case strength
    case walking
    case other

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .running: return "Laufen"
        case .cycling: return "Radfahren"
        case .indoorCycling: return "Indoor-Rad"
        case .strength: return "Krafttraining"
        case .walking: return "Gehen"
        case .other: return "Sonstiges"
        }
    }

    public var iconName: String {
        switch self {
        case .running: return "figure.run"
        case .cycling: return "bicycle"
        case .indoorCycling: return "figure.indoor.cycle"
        case .strength: return "dumbbell.fill"
        case .walking: return "figure.walk"
        case .other: return "figure.mixed.cardio"
        }
    }
}

public struct ActivityHRSample: Sendable, Codable, Equatable {
    public var t: Timestamp
    public var hr: Int
    public var rmssd: Double?
    public var dfaAlpha1: Double?
    public var cadenceSPM: Double?
    public var verticalOscillationCm: Double?
    public var balanceLeftPercent: Double?
    public var respirationBPM: Double?
    public init(
        t: Timestamp,
        hr: Int,
        rmssd: Double? = nil,
        dfaAlpha1: Double? = nil,
        cadenceSPM: Double? = nil,
        verticalOscillationCm: Double? = nil,
        balanceLeftPercent: Double? = nil,
        respirationBPM: Double? = nil
    ) {
        self.t = t
        self.hr = hr
        self.rmssd = rmssd
        self.dfaAlpha1 = dfaAlpha1
        self.cadenceSPM = cadenceSPM
        self.verticalOscillationCm = verticalOscillationCm
        self.balanceLeftPercent = balanceLeftPercent
        self.respirationBPM = respirationBPM
    }
}

public enum HeartRateZone: Int, Sendable, Codable, CaseIterable, Identifiable {
    case zone1 = 1
    case zone2 = 2
    case zone3 = 3
    case zone4 = 4
    case zone5 = 5

    public var id: Int { rawValue }

    public var displayName: String {
        switch self {
        case .zone1: return "Zone 1 · Regeneration"
        case .zone2: return "Zone 2 · Grundlagenausdauer"
        case .zone3: return "Zone 3 · Aerob / Tempo"
        case .zone4: return "Zone 4 · Schwelle"
        case .zone5: return "Zone 5 · Maximum"
        }
    }

    public var shortName: String { "Zone \(rawValue)" }

    /// Percentage bounds of max HR (Tanaka: 208 - 0.7 * age).
    public var percentRange: ClosedRange<Double> {
        switch self {
        case .zone1: return 0.50...0.60
        case .zone2: return 0.60...0.70
        case .zone3: return 0.70...0.80
        case .zone4: return 0.80...0.90
        case .zone5: return 0.90...1.00
        }
    }

    public static func estimatedMaxHR(age: Int) -> Double {
        let clampedAge = Double(min(95, max(12, age)))
        return 208.0 - 0.7 * clampedAge
    }

    public static func zone(forHeartRate hr: Double, maxHR: Double, restingHR: Double? = nil) -> HeartRateZone {
        guard maxHR > 0 else { return .zone1 }
        let pct: Double
        if let rhr = restingHR, rhr >= 30.0, maxHR > rhr + 30.0 {
            // Karvonen Heart Rate Reserve (HRR) formula
            pct = (hr - rhr) / (maxHR - rhr)
        } else {
            pct = hr / maxHR
        }
        if pct < 0.60 { return .zone1 }
        if pct < 0.70 { return .zone2 }
        if pct < 0.80 { return .zone3 }
        if pct < 0.90 { return .zone4 }
        return .zone5
    }

    public func bpmRange(maxHR: Double, restingHR: Double? = nil) -> ClosedRange<Int> {
        let safeMax = (maxHR.isFinite && maxHR > 60.0) ? min(250.0, maxHR) : 185.0
        let lowPct = percentRange.lowerBound
        let highPct = percentRange.upperBound
        let low: Double
        let high: Double
        if let rhr = restingHR, rhr.isFinite, rhr >= 30.0, safeMax > rhr + 30.0 {
            let reserve = safeMax - rhr
            low = rhr + lowPct * reserve
            high = rhr + highPct * reserve
        } else {
            low = lowPct * safeMax
            high = highPct * safeMax
        }
        let loInt = max(30, Int(low.rounded()))
        let hiInt = max(loInt, Int(high.rounded()))
        return loInt...hiInt
    }

    // MARK: - Physiological LT1/LT2 5-Zone Model

    /// Validates physiological plausibility of an LT1/LT2 pair against resting HR and max HR:
    /// `HRrest < LT1 < LT2 < HRmax` and `(LT2 - LT1) >= 10 bpm`.
    public static func isPlausibleThresholdPair(
        lt1: Int,
        lt2: Int,
        restingHR: Double?,
        maxHR: Double
    ) -> Bool {
        guard maxHR.isFinite, maxHR > 90.0, maxHR <= 250.0 else { return false }
        guard lt1 >= 60, lt2 > lt1, (lt2 - lt1) >= 10 else { return false }
        guard Double(lt2) < maxHR else { return false }
        if let rhr = restingHR, rhr.isFinite, rhr >= 25.0 {
            guard Int(rhr.rounded()) + 2 <= lt1 else { return false }
        }
        return true
    }

    /// Computes strictly monotonic, gap-free integer BPM ranges for all 5 physiological zones:
    /// - Z1 (Regeneration): < 88 % of LT1 (`30 ... z2Low - 1`)
    /// - Z2 (GA1 / Grundlage): 88 % of LT1 ... LT1
    /// - Z3 (GA2 / Tempo): (LT1 + 1) ... round(LT1 + 0.60 * (LT2 - LT1))
    /// - Z4 (Schwelle): (z3High + 1) ... LT2
    /// - Z5 (VO2max / Anaerob): (LT2 + 1) ... HRmax
    public static func physiologicalRanges(
        lt1: Int,
        lt2: Int,
        maxHR: Double,
        restingHR: Double? = nil
    ) -> [HeartRateZone: ClosedRange<Int>]? {
        guard isPlausibleThresholdPair(lt1: lt1, lt2: lt2, restingHR: restingHR, maxHR: maxHR) else {
            return nil
        }
        let maxInt = max(lt2 + 1, Int(maxHR.rounded()))
        let z1Floor = min(lt1 - 2, max(30, Int((restingHR ?? 35.0).rounded())))

        // 88% of LT1 is the lower bound of Zone 2; Zone 1 ends strictly 1 bpm below it.
        let rawZ2Low = Int((0.88 * Double(lt1)).rounded())
        let z2Low = min(lt1 - 1, max(z1Floor + 1, rawZ2Low))
        let z1High = min(lt1 - 1, max(z1Floor, z2Low - 1))

        // Zone 3 ends at LT1 + 0.60 * (LT2 - LT1), leaving at least 1 bpm for Zone 4 up to LT2.
        let rawZ3High = Int((Double(lt1) + 0.60 * Double(lt2 - lt1)).rounded())
        let z3High = min(lt2 - 1, max(lt1 + 1, rawZ3High))

        let z1Range = z1Floor...z1High
        let z2Range = (z1High + 1)...lt1
        let z3Range = (lt1 + 1)...z3High
        let z4Range = (z3High + 1)...lt2
        let z5Range = (lt2 + 1)...maxInt

        return [
            .zone1: z1Range,
            .zone2: z2Range,
            .zone3: z3Range,
            .zone4: z4Range,
            .zone5: z5Range
        ]
    }

    public static func zone(forHeartRate hr: Double, configuration: HRZoneConfiguration) -> HeartRateZone {
        guard hr.isFinite else { return .zone1 }
        if let anchors = configuration.validatedActiveAnchors,
           let ranges = physiologicalRanges(
               lt1: anchors.lt1,
               lt2: anchors.lt2,
               maxHR: configuration.maxHR,
               restingHR: configuration.restingHR
           ),
           let z1 = ranges[.zone1],
           let z2 = ranges[.zone2],
           let z3 = ranges[.zone3],
           let z4 = ranges[.zone4] {
            let hrInt = Int(hr.rounded())
            if hrInt <= z1.upperBound { return .zone1 }
            if hrInt <= z2.upperBound { return .zone2 }
            if hrInt <= z3.upperBound { return .zone3 }
            if hrInt <= z4.upperBound { return .zone4 }
            return .zone5
        }
        let karvonenRHR = configuration.useKarvonenInPercentageMode ? configuration.restingHR : nil
        return zone(forHeartRate: hr, maxHR: configuration.maxHR, restingHR: karvonenRHR)
    }

    public func bpmRange(configuration: HRZoneConfiguration) -> ClosedRange<Int> {
        if let anchors = configuration.validatedActiveAnchors,
           let ranges = Self.physiologicalRanges(
               lt1: anchors.lt1,
               lt2: anchors.lt2,
               maxHR: configuration.maxHR,
               restingHR: configuration.restingHR
           ),
           let range = ranges[self] {
            return range
        }
        let karvonenRHR = configuration.useKarvonenInPercentageMode ? configuration.restingHR : nil
        return bpmRange(maxHR: configuration.maxHR, restingHR: karvonenRHR)
    }
}

public enum HRZoneModelMode: String, Sendable, Codable, CaseIterable, Identifiable {
    case percentageMaxHR
    case physiologicalLT
    case manualLT

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .percentageMaxHR: return "Prozentual (%HRmax)"
        case .physiologicalLT: return "Physiologisch (LT1/LT2)"
        case .manualLT: return "Manuell (LT1/LT2)"
        }
    }

    public var shortName: String {
        switch self {
        case .percentageMaxHR: return "%HRmax"
        case .physiologicalLT: return "LT1/LT2"
        case .manualLT: return "Manuell"
        }
    }
}

public struct ThresholdAnchors: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let lt1BPM: Int
    public let lt2BPM: Int
    public let testDate: Date
    public let rSquared: Double?
    public let avgArtifactFraction: Double?
    public let sourceLabel: String

    public init(
        id: UUID = UUID(),
        lt1BPM: Int,
        lt2BPM: Int,
        testDate: Date,
        rSquared: Double? = nil,
        avgArtifactFraction: Double? = nil,
        sourceLabel: String = "DFA-α1-Schwellentest"
    ) {
        self.id = id
        self.lt1BPM = lt1BPM
        self.lt2BPM = lt2BPM
        self.testDate = testDate
        self.rSquared = rSquared
        self.avgArtifactFraction = avgArtifactFraction
        self.sourceLabel = sourceLabel
    }
}

public struct HRZoneConfiguration: Sendable, Codable, Equatable {
    public var mode: HRZoneModelMode
    public var maxHR: Double
    public var restingHR: Double?
    public var useKarvonenInPercentageMode: Bool
    public var physiologicalAnchors: ThresholdAnchors?
    public var manualLT1BPM: Int
    public var manualLT2BPM: Int

    public init(
        mode: HRZoneModelMode = .percentageMaxHR,
        maxHR: Double,
        restingHR: Double? = nil,
        useKarvonenInPercentageMode: Bool = false,
        physiologicalAnchors: ThresholdAnchors? = nil,
        manualLT1BPM: Int = 150,
        manualLT2BPM: Int = 175
    ) {
        self.mode = mode
        self.maxHR = maxHR
        self.restingHR = restingHR
        self.useKarvonenInPercentageMode = useKarvonenInPercentageMode
        self.physiologicalAnchors = physiologicalAnchors
        self.manualLT1BPM = manualLT1BPM
        self.manualLT2BPM = manualLT2BPM
    }

    /// Returns validated `(lt1, lt2)` when a threshold-based mode is active and passes plausibility checks;
    /// otherwise `nil` so callers fall back cleanly to `%HRmax` / Karvonen.
    public var validatedActiveAnchors: (lt1: Int, lt2: Int)? {
        switch mode {
        case .percentageMaxHR:
            return nil
        case .physiologicalLT:
            guard let a = physiologicalAnchors,
                  HeartRateZone.isPlausibleThresholdPair(
                      lt1: a.lt1BPM, lt2: a.lt2BPM, restingHR: restingHR, maxHR: maxHR
                  ) else {
                return nil
            }
            return (a.lt1BPM, a.lt2BPM)
        case .manualLT:
            guard HeartRateZone.isPlausibleThresholdPair(
                lt1: manualLT1BPM, lt2: manualLT2BPM, restingHR: restingHR, maxHR: maxHR
            ) else {
                return nil
            }
            return (manualLT1BPM, manualLT2BPM)
        }
    }

    public var isUsingPhysiologicalZones: Bool {
        validatedActiveAnchors != nil
    }
}

public struct ThresholdZoneProposal: Sendable, Codable, Equatable, Identifiable {
    public let id: UUID
    public let anchors: ThresholdAnchors
    public let rSquared: Double
    public let avgArtifactFraction: Double
    public let sampleCount: Int

    public init(
        id: UUID = UUID(),
        anchors: ThresholdAnchors,
        rSquared: Double,
        avgArtifactFraction: Double,
        sampleCount: Int
    ) {
        self.id = id
        self.anchors = anchors
        self.rSquared = rSquared
        self.avgArtifactFraction = avgArtifactFraction
        self.sampleCount = sampleCount
    }
}

public enum ThresholdValidationError: String, Error, Sendable, Equatable {
    case missingThresholds
    case belowRestingHR
    case invalidOrder
    case insufficientGap
    case aboveMaxHR
    case lowConfidence
    case highArtifacts

    public var localizedReason: String {
        switch self {
        case .missingThresholds:
            return "LT1 oder LT2 konnte aus dem Test nicht bestimmt werden."
        case .belowRestingHR:
            return "LT1 liegt nicht oberhalb des Ruhepulses."
        case .invalidOrder:
            return "LT1 muss strikt unterhalb von LT2 liegen."
        case .insufficientGap:
            return "Abstand zwischen LT1 und LT2 ist kleiner als 10 bpm."
        case .aboveMaxHR:
            return "LT2 liegt nicht unterhalb der maximalen Herzfrequenz."
        case .lowConfidence:
            return "Regressionsgüte des Tests zu gering (mind. 4 Punkte und R² ≥ 0,55 nötig)."
        case .highArtifacts:
            return "Artefaktquote im Test zu hoch (> 5 %) – Zonen werden nicht automatisch vorgeschlagen."
        }
    }
}

// MARK: - Sleep Raw RR, Historical Baseline & Validation Context

public struct RawSleepRR: Sendable, Codable, Equatable {
    public var t: Timestamp
    public var ms: Double
    public var source: EpochSource
    public init(t: Timestamp, ms: Double, source: EpochSource) {
        self.t = t; self.ms = ms; self.source = source
    }
}

public struct HistoricalNightMetrics: Sendable, Codable, Equatable {
    public var date: Timestamp
    public var totalSleepMinutes: Double
    public var restingHR: Double?
    public var avgRMSSD: Double?
    public init(date: Timestamp, totalSleepMinutes: Double, restingHR: Double?, avgRMSSD: Double?) {
        self.date = date
        self.totalSleepMinutes = totalSleepMinutes
        self.restingHR = restingHR
        self.avgRMSSD = avgRMSSD
    }
}

public enum SleepContextTag: String, Sendable, Codable, CaseIterable, Identifiable {
    case training
    case lateMeal
    case restless
    case alcohol
    case stress
    case sick

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .training: return "Training"
        case .lateMeal: return "Spätes Essen"
        case .restless: return "Unruhig / Wach"
        case .alcohol: return "Alkohol"
        case .stress: return "Stress"
        case .sick: return "Erkältet / Krank"
        }
    }

    public var iconName: String {
        switch self {
        case .training: return "figure.run"
        case .lateMeal: return "fork.knife"
        case .restless: return "bed.double"
        case .alcohol: return "wineglass"
        case .stress: return "bolt.heart"
        case .sick: return "thermometer.medium"
        }
    }
}

/// Compact packed binary codec (7 bytes/beat + LZFSE compression) for overnight raw RR persistence.
/// 30,000 beats (~8 h) compress to ~50–80 KB instead of 2–4 MB JSON.
public enum SleepRRCodec {
    private static let magic: [UInt8] = [0x48, 0x31, 0x52, 0x52] // "H1RR"
    private static let version: UInt8 = 1
    private static let headerSize = 17 // 4 magic + 1 ver + 8 baseTimestamp + 4 count
    private static let recordSize = 7  // 4 offsetMs + 2 rrMs + 1 source

    public static func encode(_ samples: [RawSleepRR]) -> Data? {
        let finite = samples.filter { $0.t.isFinite && $0.ms.isFinite }
        guard !finite.isEmpty else { return nil }
        let sorted = finite.sorted { $0.t < $1.t }
        let base = sorted[0].t
        let count = sorted.count

        var raw = Data(capacity: headerSize + count * recordSize)
        raw.append(contentsOf: magic)
        raw.append(version)

        var baseBits = base.bitPattern.littleEndian
        withUnsafeBytes(of: &baseBits) { raw.append(contentsOf: $0) }

        var countLE = UInt32(clamping: count).littleEndian
        withUnsafeBytes(of: &countLE) { raw.append(contentsOf: $0) }

        let maxOffsetMs = Double(UInt32.max)
        for sample in sorted {
            let offsetMsDouble = min(maxOffsetMs, max(0.0, (sample.t - base) * 1000.0))
            var offsetLE = UInt32(offsetMsDouble.rounded()).littleEndian
            withUnsafeBytes(of: &offsetLE) { raw.append(contentsOf: $0) }

            let rrClamped = min(65_535.0, max(0.0, sample.ms.rounded()))
            var rrLE = UInt16(rrClamped).littleEndian
            withUnsafeBytes(of: &rrLE) { raw.append(contentsOf: $0) }

            let srcByte: UInt8 = (sample.source == .backupRR) ? 1 : 0
            raw.append(srcByte)
        }

        if let compressed = try? (raw as NSData).compressed(using: .lzfse) as Data {
            return compressed
        }
        return raw
    }

    public static func decode(_ data: Data) -> [RawSleepRR] {
        guard !data.isEmpty else { return [] }
        let raw: Data
        if data.count >= 4 && Array(data.prefix(4)) == magic {
            raw = data
        } else if let decompressed = try? (data as NSData).decompressed(using: .lzfse) as Data {
            raw = decompressed
        } else {
            return []
        }

        guard raw.count >= headerSize,
              Array(raw.prefix(4)) == magic,
              raw.dropFirst(4).first == version else {
            return []
        }

        let baseBits = raw.withUnsafeBytes { ptr -> UInt64 in
            ptr.loadUnaligned(fromByteOffset: 5, as: UInt64.self)
        }
        let base = Double(bitPattern: UInt64(littleEndian: baseBits))
        guard base.isFinite else { return [] }

        let countLE = raw.withUnsafeBytes { ptr -> UInt32 in
            ptr.loadUnaligned(fromByteOffset: 13, as: UInt32.self)
        }
        let count = Int(UInt32(littleEndian: countLE))
        let maxPossibleCount = (raw.count - headerSize) / recordSize
        guard count > 0, count <= maxPossibleCount else { return [] }

        var out: [RawSleepRR] = []
        out.reserveCapacity(count)

        raw.withUnsafeBytes { ptr in
            for i in 0..<count {
                let off = headerSize + i * recordSize
                let offsetMs = UInt32(littleEndian: ptr.loadUnaligned(fromByteOffset: off, as: UInt32.self))
                let rrMs = UInt16(littleEndian: ptr.loadUnaligned(fromByteOffset: off + 4, as: UInt16.self))
                let srcByte = ptr.load(fromByteOffset: off + 6, as: UInt8.self)
                let t = base + Double(offsetMs) / 1000.0
                let src: EpochSource = (srcByte == 1) ? .backupRR : .stream
                out.append(RawSleepRR(t: t, ms: Double(rrMs), source: src))
            }
        }
        return out
    }
}

// MARK: - Outdoor GPS, Route, Splits, Laps & Intervals

public struct RoutePoint: Sendable, Codable, Equatable {
    public var t: Timestamp
    public var lat: Double
    public var lon: Double
    /// Altitude in meters (fused barometer/GPS).
    public var alt: Double
    /// Speed in m/s (>= 0).
    public var speed: Double
    /// Heart rate in bpm at this point (if available).
    public var hr: Int?
    /// Running cadence in steps/min (if available).
    public var cadence: Double?
    /// Real-time DFA-alpha1 scaling exponent (if available).
    public var dfaAlpha1: Double?

    public init(
        t: Timestamp,
        lat: Double,
        lon: Double,
        alt: Double,
        speed: Double,
        hr: Int? = nil,
        cadence: Double? = nil,
        dfaAlpha1: Double? = nil
    ) {
        self.t = t; self.lat = lat; self.lon = lon; self.alt = alt
        self.speed = speed; self.hr = hr; self.cadence = cadence; self.dfaAlpha1 = dfaAlpha1
    }
}

public struct KilometerSplit: Sendable, Codable, Equatable, Identifiable {
    public var id: Int { kmIndex }
    public var kmIndex: Int
    public var durationSeconds: Double
    public var paceSecondsPerKm: Double
    public var gapSecondsPerKm: Double
    public var avgHR: Double?
    public var elevationGain: Double
    public var elevationLoss: Double

    public init(
        kmIndex: Int,
        durationSeconds: Double,
        paceSecondsPerKm: Double,
        gapSecondsPerKm: Double,
        avgHR: Double?,
        elevationGain: Double,
        elevationLoss: Double
    ) {
        self.kmIndex = kmIndex
        self.durationSeconds = durationSeconds
        self.paceSecondsPerKm = paceSecondsPerKm
        self.gapSecondsPerKm = gapSecondsPerKm
        self.avgHR = avgHR
        self.elevationGain = elevationGain
        self.elevationLoss = elevationLoss
    }
}

public struct BestEffort: Sendable, Codable, Equatable, Identifiable {
    public var id: String { label }
    public var label: String
    public var distanceMeters: Double
    public var durationSeconds: Double
    public var paceSecondsPerKm: Double

    public init(label: String, distanceMeters: Double, durationSeconds: Double, paceSecondsPerKm: Double) {
        self.label = label
        self.distanceMeters = distanceMeters
        self.durationSeconds = durationSeconds
        self.paceSecondsPerKm = paceSecondsPerKm
    }
}

public struct ActivityLap: Sendable, Codable, Equatable, Identifiable {
    public var id: Int { index }
    public var index: Int
    public var start: Timestamp
    public var end: Timestamp
    public var distanceMeters: Double
    public var avgHR: Double?

    public init(index: Int, start: Timestamp, end: Timestamp, distanceMeters: Double, avgHR: Double?) {
        self.index = index
        self.start = start
        self.end = end
        self.distanceMeters = distanceMeters
        self.avgHR = avgHR
    }
}

public struct WorkoutIntervalPlan: Sendable, Codable, Equatable {
    public var warmupMinutes: Int
    public var workSeconds: Int
    public var restSeconds: Int
    public var repeats: Int
    public var cooldownMinutes: Int
    public var targetWorkZone: HeartRateZone

    public init(
        warmupMinutes: Int = 10,
        workSeconds: Int = 180,
        restSeconds: Int = 120,
        repeats: Int = 5,
        cooldownMinutes: Int = 5,
        targetWorkZone: HeartRateZone = .zone4
    ) {
        self.warmupMinutes = warmupMinutes
        self.workSeconds = workSeconds
        self.restSeconds = restSeconds
        self.repeats = repeats
        self.cooldownMinutes = cooldownMinutes
        self.targetWorkZone = targetWorkZone
    }
}

/// Compact LZFSE-compressed codec for `[RoutePoint]` persistence.
public enum WorkoutRouteCodec {
    public static func encode(_ points: [RoutePoint]) -> Data? {
        guard !points.isEmpty else { return nil }
        guard let json = try? JSONEncoder().encode(points) else { return nil }
        return (try? (json as NSData).compressed(using: .lzfse) as Data) ?? json
    }

    public static func decode(_ data: Data) -> [RoutePoint] {
        guard !data.isEmpty else { return [] }
        if let decompressed = try? (data as NSData).decompressed(using: .lzfse) as Data,
           let pts = try? JSONDecoder().decode([RoutePoint].self, from: decompressed) {
            return pts
        }
        return (try? JSONDecoder().decode([RoutePoint].self, from: data)) ?? []
    }
}
