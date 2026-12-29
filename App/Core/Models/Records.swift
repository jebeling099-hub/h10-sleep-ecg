// SwiftData persistence models.
// OWNER: coordinator. Additive changes only; keep docs/ARCHITECTURE.md in sync.

import Foundation
import SwiftData
import H10Analysis

private let jsonEncoder = JSONEncoder()
private let jsonDecoder = JSONDecoder()

enum EventSessionKind: String, Codable, CaseIterable {
    case sleep
    case activity
    case live

    var displayName: String {
        switch self {
        case .sleep: return "Schlaf"
        case .activity: return "Aktivität"
        case .live: return "Live-Sitzung"
        }
    }
}

@Model
final class RhythmEventRecord {
    @Attribute(.unique) var id: UUID
    var typeRaw: String
    var start: Date
    var end: Date
    var heartRate: Double?
    var detail: String
    /// JSON-encoded `ECGSnippet`, stored outside the SQLite file.
    @Attribute(.externalStorage) var snippetData: Data?
    /// Set when the event belongs to a sleep, activity, or live session.
    var sessionID: UUID?
    /// Raw `EventSessionKind` ("sleep", "activity", "live"). Defaults to "live" for lightweight migration.
    var sessionKindRaw: String = "live"
    /// Persisted Gemini AI analysis text & timestamp (optional for lightweight migration).
    var savedAIAnalysis: String?
    var savedAIAnalysisDate: Date?

    init(event: RhythmEvent, sessionID: UUID?, sessionKind: EventSessionKind = .live) {
        self.id = event.id
        self.typeRaw = event.type.rawValue
        self.start = Date(timeIntervalSince1970: event.start)
        self.end = Date(timeIntervalSince1970: event.end)
        self.heartRate = event.heartRate
        self.detail = event.detail
        self.snippetData = event.snippet.flatMap { try? jsonEncoder.encode($0) }
        self.sessionID = sessionID
        self.sessionKindRaw = sessionKind.rawValue
        self.savedAIAnalysis = nil
        self.savedAIAnalysisDate = nil
    }

    var type: RhythmEventType? { RhythmEventType(rawValue: typeRaw) }
    var snippet: ECGSnippet? { snippetData.flatMap { try? jsonDecoder.decode(ECGSnippet.self, from: $0) } }
    var sessionKind: EventSessionKind { EventSessionKind(rawValue: sessionKindRaw) ?? .live }
}

@Model
final class SleepSessionRecord {
    @Attribute(.unique) var id: UUID
    var startDate: Date
    var endDate: Date?
    /// Cached for list display / sorting.
    var score: Int?
    var totalSleepMinutes: Double
    var vesCount: Int
    var svesCount: Int
    var afibSuspectedMinutes: Double
    var usedBackupRR: Bool
    /// JSON-encoded `SleepAnalysisResult`.
    @Attribute(.externalStorage) var resultData: Data?
    /// JSON-encoded `[EpochSummary]`.
    @Attribute(.externalStorage) var epochsData: Data?
    /// Packed binary (7 bytes/beat + LZFSE) unfiltered raw RR intervals (`SleepRRCodec`).
    @Attribute(.externalStorage) var rawRRData: Data?
    /// Subjective morning recovery rating (1...5) for validation anchor.
    var subjectiveRecovery: Int?
    /// Comma-separated `SleepContextTag.rawValue` entries for validation anchor.
    var contextTagsRaw: String?
    /// Smart Alarm metadata (optional for lightweight SwiftData migration).
    var smartAlarmTriggeredAt: Date?
    var smartAlarmReasonRaw: String?
    var smartAlarmTargetTime: Date?
    var smartAlarmDetailText: String?
    /// Persisted Gemini AI analysis text & timestamp.
    var savedAIAnalysis: String?
    var savedAIAnalysisDate: Date?

    init(id: UUID = UUID(), startDate: Date) {
        self.id = id
        self.startDate = startDate
        self.endDate = nil
        self.score = nil
        self.totalSleepMinutes = 0
        self.vesCount = 0
        self.svesCount = 0
        self.afibSuspectedMinutes = 0
        self.usedBackupRR = false
        self.rawRRData = nil
        self.subjectiveRecovery = nil
        self.contextTagsRaw = nil
        self.smartAlarmTriggeredAt = nil
        self.smartAlarmReasonRaw = nil
        self.smartAlarmTargetTime = nil
        self.smartAlarmDetailText = nil
        self.savedAIAnalysis = nil
        self.savedAIAnalysisDate = nil
    }

    var result: SleepAnalysisResult? {
        get { resultData.flatMap { try? JSONDecoder().decode(SleepAnalysisResult.self, from: $0) } }
        set {
            guard let newValue else { resultData = nil; return }
            if let encoded = try? JSONEncoder().encode(newValue) {
                resultData = encoded
            }
        }
    }

    var epochs: [EpochSummary] {
        get { epochsData.flatMap { try? JSONDecoder().decode([EpochSummary].self, from: $0) } ?? [] }
        set {
            if let encoded = try? JSONEncoder().encode(newValue) {
                epochsData = encoded
            }
        }
    }

    var rawRR: [RawSleepRR] {
        get { rawRRData.map { SleepRRCodec.decode($0) } ?? [] }
        set { rawRRData = SleepRRCodec.encode(newValue) }
    }

    var contextTags: Set<SleepContextTag> {
        get {
            guard let raw = contextTagsRaw, !raw.isEmpty else { return [] }
            return Set(raw.split(separator: ",").compactMap { SleepContextTag(rawValue: String($0)) })
        }
        set {
            let sorted = newValue.map(\.rawValue).sorted()
            contextTagsRaw = sorted.isEmpty ? nil : sorted.joined(separator: ",")
        }
    }

    var smartAlarmReason: SmartAlarmTriggerReason? {
        smartAlarmReasonRaw.flatMap { SmartAlarmTriggerReason(rawValue: $0) }
    }
}

@Model
final class ActivitySessionRecord {
    @Attribute(.unique) var id: UUID
    var activityTypeRaw: String
    var startDate: Date
    var endDate: Date?
    var durationSeconds: Double
    var avgHR: Double?
    var maxHR: Int?
    var minHR: Int?
    var avgRMSSD: Double?
    var vesCount: Int
    var svesCount: Int
    /// Seconds spent in HR zones 1...5 (always 5 elements).
    var zone1Seconds: Double
    var zone2Seconds: Double
    var zone3Seconds: Double
    var zone4Seconds: Double
    var zone5Seconds: Double
    /// Whether 130 Hz ECG streaming was enabled during this activity (false = 1 Hz HR/RR power-saving mode).
    var highFrequencyECG: Bool = true
    /// Whether GPS outdoor tracking was enabled during this activity.
    var gpsEnabled: Bool = false
    var distanceMeters: Double = 0
    var movingSeconds: Double = 0
    var elevationGainMeters: Double = 0
    var elevationLossMeters: Double = 0
    var cardiacDriftPercent: Double?
    var hrr1MinDrop: Int?
    var hrr2MinDrop: Int?
    var avgDFAAlpha1: Double?
    var avgCadenceSPM: Double?
    var avgVerticalOscillationCm: Double?
    var trimpScore: Double?
    var rpeRating: Int?
    var shoeName: String?
    var notes: String?
    var stravaUploadID: String?
    /// JSON-encoded `[ActivityHRSample]` (sampled ~every 2–5 s for report chart).
    @Attribute(.externalStorage) var hrSamplesData: Data?
    /// LZFSE-compressed `[RoutePoint]` (`WorkoutRouteCodec`).
    @Attribute(.externalStorage) var routeData: Data?
    /// JSON-encoded `[ActivityLap]`.
    @Attribute(.externalStorage) var lapsData: Data?
    /// LZFSE-compressed `[RawSleepRR]` (`SleepRRCodec`) for full DFA-α1 & HRV recalculation.
    @Attribute(.externalStorage) var rawRRData: Data?
    /// Persisted Gemini AI analysis text & timestamp.
    var savedAIAnalysis: String?
    var savedAIAnalysisDate: Date?

    init(id: UUID = UUID(), activityType: ActivityType, startDate: Date, highFrequencyECG: Bool = true, gpsEnabled: Bool = false) {
        self.id = id
        self.activityTypeRaw = activityType.rawValue
        self.startDate = startDate
        self.endDate = nil
        self.durationSeconds = 0
        self.avgHR = nil
        self.maxHR = nil
        self.minHR = nil
        self.avgRMSSD = nil
        self.vesCount = 0
        self.svesCount = 0
        self.zone1Seconds = 0
        self.zone2Seconds = 0
        self.zone3Seconds = 0
        self.zone4Seconds = 0
        self.zone5Seconds = 0
        self.highFrequencyECG = highFrequencyECG
        self.gpsEnabled = gpsEnabled
        self.distanceMeters = 0
        self.movingSeconds = 0
        self.elevationGainMeters = 0
        self.elevationLossMeters = 0
        self.cardiacDriftPercent = nil
        self.hrr1MinDrop = nil
        self.hrr2MinDrop = nil
        self.avgDFAAlpha1 = nil
        self.avgCadenceSPM = nil
        self.avgVerticalOscillationCm = nil
        self.trimpScore = nil
        self.rpeRating = nil
        self.shoeName = nil
        self.notes = nil
        self.stravaUploadID = nil
        self.routeData = nil
        self.lapsData = nil
        self.rawRRData = nil
        self.savedAIAnalysis = nil
        self.savedAIAnalysisDate = nil
    }

    var activityType: ActivityType {
        ActivityType(rawValue: activityTypeRaw) ?? .other
    }

    var hrSamples: [ActivityHRSample] {
        get { hrSamplesData.flatMap { try? JSONDecoder().decode([ActivityHRSample].self, from: $0) } ?? [] }
        set {
            if let encoded = try? JSONEncoder().encode(newValue) {
                hrSamplesData = encoded
            }
        }
    }

    var routePoints: [RoutePoint] {
        get { routeData.map { WorkoutRouteCodec.decode($0) } ?? [] }
        set { routeData = WorkoutRouteCodec.encode(newValue) }
    }

    var laps: [ActivityLap] {
        get { lapsData.flatMap { try? JSONDecoder().decode([ActivityLap].self, from: $0) } ?? [] }
        set {
            if let encoded = try? JSONEncoder().encode(newValue) {
                lapsData = encoded
            }
        }
    }

    var rawRR: [RawSleepRR] {
        get { rawRRData.map { SleepRRCodec.decode($0) } ?? [] }
        set { rawRRData = SleepRRCodec.encode(newValue) }
    }

    func seconds(in zone: HeartRateZone) -> Double {
        switch zone {
        case .zone1: return zone1Seconds
        case .zone2: return zone2Seconds
        case .zone3: return zone3Seconds
        case .zone4: return zone4Seconds
        case .zone5: return zone5Seconds
        }
    }
}

@Model
final class LiveSessionRecord {
    @Attribute(.unique) var id: UUID
    var startDate: Date
    var endDate: Date?
    var deviceName: String?

    init(id: UUID = UUID(), startDate: Date, deviceName: String?) {
        self.id = id
        self.startDate = startDate
        self.endDate = nil
        self.deviceName = deviceName
    }
}

@Model
final class ShoeRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var maxKm: Double
    var initialKm: Double
    var isDefault: Bool

    init(id: UUID = UUID(), name: String, maxKm: Double = 700.0, initialKm: Double = 0.0, isDefault: Bool = false) {
        self.id = id
        self.name = name
        self.maxKm = maxKm
        self.initialKm = initialKm
        self.isDefault = isDefault
    }
}
