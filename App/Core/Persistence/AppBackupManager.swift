import Foundation
import SwiftData
import H10Analysis

/// Versioned full-database JSON backup & restore (excludes Keychain secrets/API keys).
/// Essential for sideloaded installations (Sideloadly / 7-day refresh) so no sleep, activity,
/// ECG event, shoe, or AI memory history is ever lost.
struct AppBackupPayload: Codable {
    let schemaVersion: Int
    let exportedAt: Date
    let userAge: Int
    let useCustomMaxHR: Bool
    let customMaxHR: Int
    let useKarvonenZones: Bool
    let manualRestingHR: Int
    let aiMemory: [AIMemoryItem]
    let shoes: [ShoeDTO]
    let sleepSessions: [SleepDTO]
    let activities: [ActivityDTO]
    let rhythmEvents: [RhythmEventDTO]
    let liveSessions: [LiveSessionDTO]
    /// Optional tombstones (for automatic deletion sync across iPhone & iPad).
    let deletedSleepIDs: [UUID]?
    let deletedActivityIDs: [UUID]?
    let deletedEventIDs: [UUID]?
    let deletedShoeIDs: [UUID]?
    /// Optional physiological zone & threshold settings (v2+, fully backwards-compatible).
    let hrZoneModelModeRaw: String?
    let manualLT1BPM: Int?
    let manualLT2BPM: Int?
    let activeThresholdAnchors: ThresholdAnchors?
    let thresholdHistory: [ThresholdAnchors]?
    let smartAlarmConfigData: Data?
    let voiceCoachConfigData: Data?
    let weeklyGoalConfigData: Data?
    let batterySync: BatterySyncSnapshot?
    let settingsModifiedAt: Date?

    struct ShoeDTO: Codable {
        let id: UUID
        let name: String
        let maxKm: Double
        let initialKm: Double
        let isDefault: Bool
    }

    struct SleepDTO: Codable {
        let id: UUID
        let startDate: Date
        let endDate: Date?
        let score: Int?
        let totalSleepMinutes: Double
        let vesCount: Int
        let svesCount: Int
        let afibSuspectedMinutes: Double
        let usedBackupRR: Bool
        let resultData: Data?
        let epochsData: Data?
        let rawRRData: Data?
        let subjectiveRecovery: Int?
        let contextTagsRaw: String?
        let smartAlarmTriggeredAt: Date?
        let smartAlarmReasonRaw: String?
        let smartAlarmTargetTime: Date?
        let smartAlarmDetailText: String?
        let savedAIAnalysis: String?
        let savedAIAnalysisDate: Date?
    }

    struct ActivityDTO: Codable {
        let id: UUID
        let activityTypeRaw: String
        let startDate: Date
        let endDate: Date?
        let durationSeconds: Double
        let avgHR: Double?
        let maxHR: Int?
        let minHR: Int?
        let avgRMSSD: Double?
        let vesCount: Int
        let svesCount: Int
        let zone1Seconds: Double
        let zone2Seconds: Double
        let zone3Seconds: Double
        let zone4Seconds: Double
        let zone5Seconds: Double
        let highFrequencyECG: Bool
        let gpsEnabled: Bool
        let distanceMeters: Double
        let movingSeconds: Double
        let elevationGainMeters: Double
        let elevationLossMeters: Double
        let cardiacDriftPercent: Double?
        let hrr1MinDrop: Int?
        let hrr2MinDrop: Int?
        let avgDFAAlpha1: Double?
        let avgCadenceSPM: Double?
        let avgVerticalOscillationCm: Double?
        let trimpScore: Double?
        let rpeRating: Int?
        let shoeName: String?
        let notes: String?
        let stravaUploadID: String?
        let hrSamplesData: Data?
        let routeData: Data?
        let lapsData: Data?
        let rawRRData: Data?
        let savedAIAnalysis: String?
        let savedAIAnalysisDate: Date?
    }

    struct RhythmEventDTO: Codable {
        let id: UUID
        let typeRaw: String
        let start: Date
        let end: Date
        let heartRate: Double?
        let detail: String
        let snippetData: Data?
        let sessionID: UUID?
        let sessionKindRaw: String
        let savedAIAnalysis: String?
        let savedAIAnalysisDate: Date?
    }

    struct LiveSessionDTO: Codable {
        let id: UUID
        let startDate: Date
        let endDate: Date?
        let deviceName: String?
    }
}

struct AppBackupRestoreReport {
    let importedSleeps: Int
    let importedActivities: Int
    let importedEvents: Int
    let importedShoes: Int
    let importedMemories: Int
    let deletedCount: Int

    var summaryText: String {
        var base = "Wiederhergestellt: \(importedSleeps) Nächte, \(importedActivities) Aktivitäten, \(importedEvents) Ereignisse, \(importedShoes) Schuhe, \(importedMemories) KI-Infos."
        if deletedCount > 0 {
            base += " (\(deletedCount) gelöschte Einträge synchron entfernt.)"
        }
        return base
    }
}

enum AppBackupError: LocalizedError {
    case unsupportedSchema(Int)

    var errorDescription: String? {
        switch self {
        case let .unsupportedSchema(ver):
            return "Backup-Format (Version \(ver)) wird von dieser App-Version nicht unterstützt."
        }
    }
}

@MainActor
enum AppBackupManager {
    private static let lastSettingsImportDateKey = "h10.backup.lastSettingsImportDate"

    static func exportBackupData(context: ModelContext) throws -> Data {
        let engine = AppEngine.shared
        let sync = AppSyncManager.shared
        let sleeps = try context.fetch(FetchDescriptor<SleepSessionRecord>())
        let acts = try context.fetch(FetchDescriptor<ActivitySessionRecord>())
        let events = try context.fetch(FetchDescriptor<RhythmEventRecord>())
        let lives = try context.fetch(FetchDescriptor<LiveSessionRecord>())
        let shoes = try context.fetch(FetchDescriptor<ShoeRecord>())

        let payload = AppBackupPayload(
            schemaVersion: 1,
            exportedAt: Date(),
            userAge: engine.userAge,
            useCustomMaxHR: engine.useCustomMaxHR,
            customMaxHR: engine.customMaxHR,
            useKarvonenZones: engine.useKarvonenZones,
            manualRestingHR: engine.manualRestingHR,
            aiMemory: AIMemoryStore.shared.items,
            shoes: shoes.map { .init(id: $0.id, name: $0.name, maxKm: $0.maxKm, initialKm: $0.initialKm, isDefault: $0.isDefault) },
            sleepSessions: sleeps.map {
                .init(
                    id: $0.id, startDate: $0.startDate, endDate: $0.endDate,
                    score: $0.score, totalSleepMinutes: $0.totalSleepMinutes,
                    vesCount: $0.vesCount, svesCount: $0.svesCount,
                    afibSuspectedMinutes: $0.afibSuspectedMinutes, usedBackupRR: $0.usedBackupRR,
                    resultData: $0.resultData, epochsData: $0.epochsData, rawRRData: $0.rawRRData,
                    subjectiveRecovery: $0.subjectiveRecovery, contextTagsRaw: $0.contextTagsRaw,
                    smartAlarmTriggeredAt: $0.smartAlarmTriggeredAt, smartAlarmReasonRaw: $0.smartAlarmReasonRaw,
                    smartAlarmTargetTime: $0.smartAlarmTargetTime,
                    smartAlarmDetailText: $0.smartAlarmDetailText,
                    savedAIAnalysis: $0.savedAIAnalysis, savedAIAnalysisDate: $0.savedAIAnalysisDate
                )
            },
            activities: acts.map {
                .init(
                    id: $0.id, activityTypeRaw: $0.activityTypeRaw, startDate: $0.startDate, endDate: $0.endDate,
                    durationSeconds: $0.durationSeconds, avgHR: $0.avgHR, maxHR: $0.maxHR, minHR: $0.minHR,
                    avgRMSSD: $0.avgRMSSD, vesCount: $0.vesCount, svesCount: $0.svesCount,
                    zone1Seconds: $0.zone1Seconds, zone2Seconds: $0.zone2Seconds, zone3Seconds: $0.zone3Seconds,
                    zone4Seconds: $0.zone4Seconds, zone5Seconds: $0.zone5Seconds,
                    highFrequencyECG: $0.highFrequencyECG, gpsEnabled: $0.gpsEnabled,
                    distanceMeters: $0.distanceMeters, movingSeconds: $0.movingSeconds,
                    elevationGainMeters: $0.elevationGainMeters, elevationLossMeters: $0.elevationLossMeters,
                    cardiacDriftPercent: $0.cardiacDriftPercent, hrr1MinDrop: $0.hrr1MinDrop, hrr2MinDrop: $0.hrr2MinDrop,
                    avgDFAAlpha1: $0.avgDFAAlpha1, avgCadenceSPM: $0.avgCadenceSPM,
                    avgVerticalOscillationCm: $0.avgVerticalOscillationCm,
                    trimpScore: $0.trimpScore, rpeRating: $0.rpeRating, shoeName: $0.shoeName,
                    notes: $0.notes, stravaUploadID: $0.stravaUploadID,
                    hrSamplesData: $0.hrSamplesData, routeData: $0.routeData, lapsData: $0.lapsData,
                    rawRRData: $0.rawRRData,
                    savedAIAnalysis: $0.savedAIAnalysis, savedAIAnalysisDate: $0.savedAIAnalysisDate
                )
            },
            rhythmEvents: events.map {
                .init(
                    id: $0.id, typeRaw: $0.typeRaw, start: $0.start, end: $0.end,
                    heartRate: $0.heartRate, detail: $0.detail, snippetData: $0.snippetData,
                    sessionID: $0.sessionID, sessionKindRaw: $0.sessionKindRaw,
                    savedAIAnalysis: $0.savedAIAnalysis, savedAIAnalysisDate: $0.savedAIAnalysisDate
                )
            },
            liveSessions: lives.map {
                .init(id: $0.id, startDate: $0.startDate, endDate: $0.endDate, deviceName: $0.deviceName)
            },
            deletedSleepIDs: Array(sync.deletedSleepIDs),
            deletedActivityIDs: Array(sync.deletedActivityIDs),
            deletedEventIDs: Array(sync.deletedEventIDs),
            deletedShoeIDs: Array(sync.deletedShoeIDs),
            hrZoneModelModeRaw: engine.hrZoneModelMode.rawValue,
            manualLT1BPM: engine.manualLT1BPM,
            manualLT2BPM: engine.manualLT2BPM,
            activeThresholdAnchors: engine.activeThresholdAnchors,
            thresholdHistory: engine.thresholdHistory,
            smartAlarmConfigData: try? JSONEncoder().encode(engine.smartAlarmConfig),
            voiceCoachConfigData: try? JSONEncoder().encode(engine.voiceCoachConfig),
            weeklyGoalConfigData: UserDefaults.standard.data(forKey: "h10.weeklyGoalConfig"),
            batterySync: BatteryHistoryStore.shared.exportSyncSnapshot(),
            settingsModifiedAt: (UserDefaults.standard.double(forKey: lastSettingsImportDateKey) > 0)
                ? Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: lastSettingsImportDateKey))
                : Date()
        )

        let encoder = JSONEncoder()
        let isoFractional = Self.isoFractionalFormatter
        encoder.dateEncodingStrategy = .custom { date, enc in
            var container = enc.singleValueContainer()
            try container.encode(isoFractional.string(from: date))
        }
        return try encoder.encode(payload)
    }

    private static let isoFractionalFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoWholeFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let backupFilenameFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd_HHmm"
        return df
    }()

    static func exportBackupFile(context: ModelContext) throws -> URL {
        let data = try exportBackupData(context: context)

        let filename = "H10_Backup_\(backupFilenameFormatter.string(from: Date())).json"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func importBackup(
        from data: Data,
        context: ModelContext,
        overwriteSettings: Bool = false
    ) throws -> AppBackupRestoreReport {
        let decoder = JSONDecoder()
        let isoFractional = Self.isoFractionalFormatter
        let isoWhole = Self.isoWholeFormatter
        decoder.dateDecodingStrategy = .custom { dec in
            let container = try dec.singleValueContainer()
            let str = try container.decode(String.self)
            if let d = isoFractional.date(from: str) ?? isoWhole.date(from: str) {
                return d
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Ungültiges ISO8601-Datum: \(str)")
        }
        let payload = try decoder.decode(AppBackupPayload.self, from: data)
        guard payload.schemaVersion == 1 else {
            throw AppBackupError.unsupportedSchema(payload.schemaVersion)
        }

        // 1. Merge incoming tombstones so deletions propagate cleanly across devices
        let sync = AppSyncManager.shared
        sync.mergeTombstones(
            sleeps: payload.deletedSleepIDs ?? [],
            activities: payload.deletedActivityIDs ?? [],
            events: payload.deletedEventIDs ?? [],
            shoes: payload.deletedShoeIDs ?? []
        )
        let tombSleeps = sync.deletedSleepIDs
        let tombActs = sync.deletedActivityIDs
        let tombEvents = sync.deletedEventIDs
        let tombShoes = sync.deletedShoeIDs

        // 2. Delete any local records matching merged tombstones
        let localSleeps = try context.fetch(FetchDescriptor<SleepSessionRecord>())
        let localActs = try context.fetch(FetchDescriptor<ActivitySessionRecord>())
        let localEvents = try context.fetch(FetchDescriptor<RhythmEventRecord>())
        let localShoes = try context.fetch(FetchDescriptor<ShoeRecord>())
        var deletedCount = 0

        for rec in localSleeps where tombSleeps.contains(rec.id) {
            context.delete(rec)
            deletedCount += 1
        }
        for rec in localActs where tombActs.contains(rec.id) {
            context.delete(rec)
            deletedCount += 1
        }
        for rec in localEvents where tombEvents.contains(rec.id) {
            context.delete(rec)
            deletedCount += 1
        }
        for rec in localShoes where tombShoes.contains(rec.id) {
            context.delete(rec)
            deletedCount += 1
        }

        // Existing IDs & lookup maps for safe merge + gentle backfilling of missing fields
        var existingSleepMap: [UUID: SleepSessionRecord] = [:]
        for rec in localSleeps where !tombSleeps.contains(rec.id) {
            existingSleepMap[rec.id] = rec
        }
        var existingActMap: [UUID: ActivitySessionRecord] = [:]
        for rec in localActs where !tombActs.contains(rec.id) {
            existingActMap[rec.id] = rec
        }
        var existingEventMap: [UUID: RhythmEventRecord] = [:]
        for rec in localEvents where !tombEvents.contains(rec.id) {
            existingEventMap[rec.id] = rec
        }
        var existingLiveIDs = Set((try context.fetch(FetchDescriptor<LiveSessionRecord>())).map(\.id))
        let remainingShoes = localShoes.filter { !tombShoes.contains($0.id) }
        var existingShoeIDs = Set(remainingShoes.map(\.id))
        var hasDefaultShoe = remainingShoes.contains(where: \.isDefault)

        var impSleeps = 0
        for s in payload.sleepSessions where !tombSleeps.contains(s.id) {
            if let existing = existingSleepMap[s.id] {
                if existing.endDate == nil, let incomingEnd = s.endDate {
                    existing.endDate = incomingEnd
                    existing.score = s.score ?? existing.score
                    existing.totalSleepMinutes = s.totalSleepMinutes > 0 ? s.totalSleepMinutes : existing.totalSleepMinutes
                    existing.vesCount = max(existing.vesCount, s.vesCount)
                    existing.svesCount = max(existing.svesCount, s.svesCount)
                    existing.afibSuspectedMinutes = max(existing.afibSuspectedMinutes, s.afibSuspectedMinutes)
                    existing.usedBackupRR = existing.usedBackupRR || s.usedBackupRR
                    if existing.resultData == nil { existing.resultData = s.resultData }
                    if existing.epochsData == nil { existing.epochsData = s.epochsData }
                    if existing.rawRRData == nil { existing.rawRRData = s.rawRRData }
                }
                if (existing.contextTagsRaw?.isEmpty ?? true), let incomingTags = s.contextTagsRaw, !incomingTags.isEmpty {
                    existing.contextTagsRaw = incomingTags
                }
                if existing.subjectiveRecovery == nil, let incomingSubj = s.subjectiveRecovery {
                    existing.subjectiveRecovery = incomingSubj
                }
                if (existing.savedAIAnalysis?.isEmpty ?? true), let incomingAI = s.savedAIAnalysis, !incomingAI.isEmpty {
                    existing.savedAIAnalysis = incomingAI
                    existing.savedAIAnalysisDate = s.savedAIAnalysisDate
                }
                continue
            }
            let rec = SleepSessionRecord(id: s.id, startDate: s.startDate)
            rec.endDate = s.endDate
            rec.score = s.score
            rec.totalSleepMinutes = s.totalSleepMinutes
            rec.vesCount = s.vesCount
            rec.svesCount = s.svesCount
            rec.afibSuspectedMinutes = s.afibSuspectedMinutes
            rec.usedBackupRR = s.usedBackupRR
            rec.resultData = s.resultData
            rec.epochsData = s.epochsData
            rec.rawRRData = s.rawRRData
            rec.subjectiveRecovery = s.subjectiveRecovery
            rec.contextTagsRaw = s.contextTagsRaw
            rec.smartAlarmTriggeredAt = s.smartAlarmTriggeredAt
            rec.smartAlarmReasonRaw = s.smartAlarmReasonRaw
            rec.smartAlarmTargetTime = s.smartAlarmTargetTime
            rec.smartAlarmDetailText = s.smartAlarmDetailText
            rec.savedAIAnalysis = s.savedAIAnalysis
            rec.savedAIAnalysisDate = s.savedAIAnalysisDate
            existingSleepMap[s.id] = rec
            context.insert(rec)
            impSleeps += 1
        }

        var impActs = 0
        for a in payload.activities where !tombActs.contains(a.id) {
            if let existing = existingActMap[a.id] {
                if existing.rawRRData == nil, let v = a.rawRRData {
                    existing.rawRRData = v
                }
                if existing.hrr1MinDrop == nil, let v = a.hrr1MinDrop {
                    existing.hrr1MinDrop = v
                }
                if existing.hrr2MinDrop == nil, let v = a.hrr2MinDrop {
                    existing.hrr2MinDrop = v
                }
                if (existing.stravaUploadID?.isEmpty ?? true), let v = a.stravaUploadID, !v.isEmpty {
                    existing.stravaUploadID = v
                }
                if (existing.notes?.isEmpty ?? true), let v = a.notes, !v.isEmpty {
                    existing.notes = v
                }
                if (existing.savedAIAnalysis?.isEmpty ?? true), let v = a.savedAIAnalysis, !v.isEmpty {
                    existing.savedAIAnalysis = v
                    existing.savedAIAnalysisDate = a.savedAIAnalysisDate
                }
                continue
            }
            let type = ActivityType(rawValue: a.activityTypeRaw) ?? .other
            let rec = ActivitySessionRecord(id: a.id, activityType: type, startDate: a.startDate, highFrequencyECG: a.highFrequencyECG, gpsEnabled: a.gpsEnabled)
            rec.endDate = a.endDate
            rec.durationSeconds = a.durationSeconds
            rec.avgHR = a.avgHR
            rec.maxHR = a.maxHR
            rec.minHR = a.minHR
            rec.avgRMSSD = a.avgRMSSD
            rec.vesCount = a.vesCount
            rec.svesCount = a.svesCount
            rec.zone1Seconds = a.zone1Seconds
            rec.zone2Seconds = a.zone2Seconds
            rec.zone3Seconds = a.zone3Seconds
            rec.zone4Seconds = a.zone4Seconds
            rec.zone5Seconds = a.zone5Seconds
            rec.distanceMeters = a.distanceMeters
            rec.movingSeconds = a.movingSeconds
            rec.elevationGainMeters = a.elevationGainMeters
            rec.elevationLossMeters = a.elevationLossMeters
            rec.cardiacDriftPercent = a.cardiacDriftPercent
            rec.hrr1MinDrop = a.hrr1MinDrop
            rec.hrr2MinDrop = a.hrr2MinDrop
            rec.avgDFAAlpha1 = a.avgDFAAlpha1
            rec.avgCadenceSPM = a.avgCadenceSPM
            rec.avgVerticalOscillationCm = a.avgVerticalOscillationCm
            rec.trimpScore = a.trimpScore
            rec.rpeRating = a.rpeRating
            rec.shoeName = a.shoeName
            rec.notes = a.notes
            rec.stravaUploadID = a.stravaUploadID
            rec.hrSamplesData = a.hrSamplesData
            rec.routeData = a.routeData
            rec.lapsData = a.lapsData
            rec.rawRRData = a.rawRRData
            rec.savedAIAnalysis = a.savedAIAnalysis
            rec.savedAIAnalysisDate = a.savedAIAnalysisDate
            existingActMap[a.id] = rec
            context.insert(rec)
            impActs += 1
        }

        var impEvents = 0
        for e in payload.rhythmEvents where !tombEvents.contains(e.id) {
            if let existing = existingEventMap[e.id] {
                if (existing.savedAIAnalysis?.isEmpty ?? true), let v = e.savedAIAnalysis, !v.isEmpty {
                    existing.savedAIAnalysis = v
                    existing.savedAIAnalysisDate = e.savedAIAnalysisDate
                }
                continue
            }
            guard let parsedType = RhythmEventType(rawValue: e.typeRaw) else { continue }
            let synthetic = RhythmEvent(
                id: e.id,
                type: parsedType,
                start: e.start.timeIntervalSince1970,
                end: e.end.timeIntervalSince1970,
                heartRate: e.heartRate,
                detail: e.detail,
                snippet: nil
            )
            let kind = EventSessionKind(rawValue: e.sessionKindRaw) ?? .live
            let rec = RhythmEventRecord(event: synthetic, sessionID: e.sessionID, sessionKind: kind)
            rec.snippetData = e.snippetData
            rec.savedAIAnalysis = e.savedAIAnalysis
            rec.savedAIAnalysisDate = e.savedAIAnalysisDate
            existingEventMap[e.id] = rec
            context.insert(rec)
            impEvents += 1
        }

        for l in payload.liveSessions where !existingLiveIDs.contains(l.id) {
            existingLiveIDs.insert(l.id)
            let rec = LiveSessionRecord(id: l.id, startDate: l.startDate, deviceName: l.deviceName)
            rec.endDate = l.endDate
            context.insert(rec)
        }

        var impShoes = 0
        for sh in payload.shoes where !existingShoeIDs.contains(sh.id) && !tombShoes.contains(sh.id) {
            existingShoeIDs.insert(sh.id)
            let makeDefault = sh.isDefault && !hasDefaultShoe
            if makeDefault { hasDefaultShoe = true }
            let rec = ShoeRecord(id: sh.id, name: sh.name, maxKm: sh.maxKm, initialKm: sh.initialKm, isDefault: makeDefault)
            context.insert(rec)
            impShoes += 1
        }

        do {
            try context.save()
        } catch {
            context.rollback()
            throw error
        }

        // Apply profile & zone preferences only AFTER SwiftData commit succeeds,
        // and only when explicitly overwriting or when the incoming settings timestamp is strictly newer
        // than the local timestamp (prevents stale peers from overwriting a newer customMaxHR = 223).
        let engine = AppEngine.shared
        let defaults = UserDefaults.standard
        let lastImportTs = defaults.double(forKey: lastSettingsImportDateKey)
        let lastImportDate = lastImportTs > 0 ? Date(timeIntervalSince1970: lastImportTs) : .distantPast
        let incomingSettingsDate = payload.settingsModifiedAt ?? payload.exportedAt
        if overwriteSettings || incomingSettingsDate > lastImportDate {
            engine.userAge = payload.userAge
            engine.useCustomMaxHR = payload.useCustomMaxHR
            engine.customMaxHR = payload.customMaxHR
            engine.useKarvonenZones = payload.useKarvonenZones
            engine.manualRestingHR = payload.manualRestingHR
            if let modeRaw = payload.hrZoneModelModeRaw, let mode = HRZoneModelMode(rawValue: modeRaw) {
                engine.hrZoneModelMode = mode
            }
            if let lt1 = payload.manualLT1BPM { engine.manualLT1BPM = lt1 }
            if let lt2 = payload.manualLT2BPM { engine.manualLT2BPM = lt2 }
            engine.restoreThresholdState(anchors: payload.activeThresholdAnchors, history: payload.thresholdHistory)
            if overwriteSettings {
                if let alarmData = payload.smartAlarmConfigData,
                   let alarm = try? JSONDecoder().decode(SmartAlarmConfig.self, from: alarmData) {
                    engine.smartAlarmConfig = alarm
                }
                if let voiceData = payload.voiceCoachConfigData,
                   let voice = try? JSONDecoder().decode(VoiceCoachConfig.self, from: voiceData) {
                    engine.voiceCoachConfig = voice
                }
                if let goalData = payload.weeklyGoalConfigData {
                    defaults.set(goalData, forKey: "h10.weeklyGoalConfig")
                }
            }
            defaults.set(incomingSettingsDate.timeIntervalSince1970, forKey: lastSettingsImportDateKey)
        }
        engine.refreshAfterBackupRestore()

        if let incomingBattery = payload.batterySync {
            BatteryHistoryStore.shared.mergeSyncSnapshot(incomingBattery)
        }

        let impMemories = AIMemoryStore.shared.mergeRestored(payload.aiMemory)

        return AppBackupRestoreReport(
            importedSleeps: impSleeps,
            importedActivities: impActs,
            importedEvents: impEvents,
            importedShoes: impShoes,
            importedMemories: impMemories,
            deletedCount: deletedCount
        )
    }
}
