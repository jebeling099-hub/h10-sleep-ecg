import Foundation
import SwiftData
import Observation

/// Entitlement-free automatic iPhone <-> iPad sync via a user-selected shared folder
/// (e.g. `iCloud Drive/H10Sync`). Works 100% with Sideloadly / free Apple IDs where
/// CloudKit entitlements are unavailable.
///
/// Each device writes its own snapshot file (`h10_sync_<deviceID>.json`) via
/// `NSFileCoordinator` so devices never overwrite each other, safely merges
/// incoming records from peer devices, and propagates deletions via persistent tombstones.
@MainActor
@Observable
final class AppSyncManager {
    static let shared = AppSyncManager()

    private enum Keys {
        static let folderBookmark = "h10.sync.folderBookmark"
        static let folderName = "h10.sync.folderName"
        static let deviceID = "h10.sync.deviceID"
        static let autoSyncEnabled = "h10.sync.autoSyncEnabled"
        static let lastSyncDate = "h10.sync.lastSyncDate"
        static let deletedSleeps = "h10.sync.deletedSleeps"
        static let deletedActivities = "h10.sync.deletedActivities"
        static let deletedEvents = "h10.sync.deletedEvents"
        static let deletedShoes = "h10.sync.deletedShoes"
    }

    private let defaults = UserDefaults.standard
    private let filePrefix = "h10_sync_"
    private let maxTombstonesPerType = 1_000

    private(set) var folderName: String?
    private(set) var lastSyncDate: Date?
    private(set) var isSyncing: Bool = false
    private(set) var lastStatusMessage: String?
    private(set) var lastStatusIsError: Bool = false

    private var needsFollowUpSync: Bool = false

    private var deletedSleepMap: [UUID: Date]
    private var deletedActivityMap: [UUID: Date]
    private var deletedEventMap: [UUID: Date]
    private var deletedShoeMap: [UUID: Date]

    var deletedSleepIDs: Set<UUID> { Set(deletedSleepMap.keys) }
    var deletedActivityIDs: Set<UUID> { Set(deletedActivityMap.keys) }
    var deletedEventIDs: Set<UUID> { Set(deletedEventMap.keys) }
    var deletedShoeIDs: Set<UUID> { Set(deletedShoeMap.keys) }

    var autoSyncEnabled: Bool {
        didSet {
            defaults.set(autoSyncEnabled, forKey: Keys.autoSyncEnabled)
        }
    }

    var isConfigured: Bool {
        defaults.data(forKey: Keys.folderBookmark) != nil
    }

    private var thisDeviceID: String {
        if let existing = defaults.string(forKey: Keys.deviceID), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString.prefix(8).lowercased()
        let id = String(created)
        defaults.set(id, forKey: Keys.deviceID)
        return id
    }

    private init() {
        let ud = UserDefaults.standard
        self.folderName = ud.string(forKey: Keys.folderName)
        let autoObj = ud.object(forKey: Keys.autoSyncEnabled)
        self.autoSyncEnabled = autoObj == nil ? true : ud.bool(forKey: Keys.autoSyncEnabled)
        let ts = ud.double(forKey: Keys.lastSyncDate)
        self.lastSyncDate = ts > 0 ? Date(timeIntervalSince1970: ts) : nil

        self.deletedSleepMap = Self.loadTombstoneMap(from: ud, key: Keys.deletedSleeps)
        self.deletedActivityMap = Self.loadTombstoneMap(from: ud, key: Keys.deletedActivities)
        self.deletedEventMap = Self.loadTombstoneMap(from: ud, key: Keys.deletedEvents)
        self.deletedShoeMap = Self.loadTombstoneMap(from: ud, key: Keys.deletedShoes)
    }

    // MARK: - Tombstone Management

    func recordDeletedSleep(_ id: UUID, linkedEventIDs: [UUID] = [], context: ModelContext) {
        let now = Date()
        deletedSleepMap[id] = now
        for evID in linkedEventIDs { deletedEventMap[evID] = now }
        persistTombstones()
        syncIfConfigured(context: context, silent: true)
    }

    func recordDeletedActivity(_ id: UUID, linkedEventIDs: [UUID] = [], context: ModelContext) {
        let now = Date()
        deletedActivityMap[id] = now
        for evID in linkedEventIDs { deletedEventMap[evID] = now }
        persistTombstones()
        syncIfConfigured(context: context, silent: true)
    }

    func recordDeletedEvent(_ id: UUID, context: ModelContext) {
        deletedEventMap[id] = Date()
        persistTombstones()
        syncIfConfigured(context: context, silent: true)
    }

    func recordDeletedShoe(_ id: UUID, context: ModelContext) {
        deletedShoeMap[id] = Date()
        persistTombstones()
        syncIfConfigured(context: context, silent: true)
    }

    func mergeTombstones(sleeps: [UUID], activities: [UUID], events: [UUID], shoes: [UUID]) {
        let now = Date()
        var changed = false
        for id in sleeps where deletedSleepMap[id] == nil {
            deletedSleepMap[id] = now
            changed = true
        }
        for id in activities where deletedActivityMap[id] == nil {
            deletedActivityMap[id] = now
            changed = true
        }
        for id in events where deletedEventMap[id] == nil {
            deletedEventMap[id] = now
            changed = true
        }
        for id in shoes where deletedShoeMap[id] == nil {
            deletedShoeMap[id] = now
            changed = true
        }
        if changed {
            persistTombstones()
        }
    }

    private func persistTombstones() {
        Self.saveTombstoneMap(&deletedSleepMap, to: defaults, key: Keys.deletedSleeps, limit: maxTombstonesPerType)
        Self.saveTombstoneMap(&deletedActivityMap, to: defaults, key: Keys.deletedActivities, limit: maxTombstonesPerType)
        Self.saveTombstoneMap(&deletedEventMap, to: defaults, key: Keys.deletedEvents, limit: maxTombstonesPerType)
        Self.saveTombstoneMap(&deletedShoeMap, to: defaults, key: Keys.deletedShoes, limit: maxTombstonesPerType)
    }

    private static func loadTombstoneMap(from defaults: UserDefaults, key: String) -> [UUID: Date] {
        // New format: Dictionary [UUID string: TimeInterval]
        if let dict = defaults.dictionary(forKey: key) as? [String: Double] {
            var result: [UUID: Date] = [:]
            result.reserveCapacity(dict.count)
            for (k, ts) in dict {
                if let id = UUID(uuidString: k) {
                    result[id] = Date(timeIntervalSince1970: ts)
                }
            }
            return result
        }
        // Backwards-compatible fallback for legacy [String] arrays
        if let strings = defaults.stringArray(forKey: key) {
            let legacyDate = Date(timeIntervalSince1970: 0)
            var result: [UUID: Date] = [:]
            result.reserveCapacity(strings.count)
            for s in strings {
                if let id = UUID(uuidString: s) {
                    result[id] = legacyDate
                }
            }
            return result
        }
        return [:]
    }

    private static func saveTombstoneMap(_ map: inout [UUID: Date], to defaults: UserDefaults, key: String, limit: Int) {
        if map.count > limit {
            let newest = map.sorted { $0.value > $1.value }.prefix(limit)
            map = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
        }
        var raw: [String: Double] = [:]
        raw.reserveCapacity(map.count)
        for (id, date) in map {
            raw[id.uuidString] = date.timeIntervalSince1970
        }
        defaults.set(raw, forKey: key)
    }

    // MARK: - Folder Configuration

    func setSyncFolder(_ url: URL) throws {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let bookmark = try url.bookmarkData(
            options: [.minimalBookmark],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        defaults.set(bookmark, forKey: Keys.folderBookmark)
        defaults.set(url.lastPathComponent, forKey: Keys.folderName)
        self.folderName = url.lastPathComponent
        self.lastStatusIsError = false
        self.lastStatusMessage = "Sync-Ordner „\(url.lastPathComponent)“ verbunden."
    }

    func disconnectFolder() {
        defaults.removeObject(forKey: Keys.folderBookmark)
        defaults.removeObject(forKey: Keys.folderName)
        self.folderName = nil
        self.lastStatusIsError = false
        self.lastStatusMessage = "Automatische Synchronisation getrennt."
    }

    func syncIfConfigured(context: ModelContext, silent: Bool = false) {
        guard isConfigured, autoSyncEnabled || !silent else { return }
        if isSyncing {
            needsFollowUpSync = true
            return
        }
        Task { @MainActor [weak self] in
            await self?.performSync(context: context, silent: silent)
        }
    }

    func performSync(context: ModelContext, silent: Bool = false) async {
        if isSyncing {
            needsFollowUpSync = true
            return
        }
        guard let bookmark = defaults.data(forKey: Keys.folderBookmark) else {
            if !silent {
                lastStatusIsError = true
                lastStatusMessage = "Kein Sync-Ordner ausgewählt."
            }
            return
        }

        isSyncing = true
        defer {
            isSyncing = false
            if needsFollowUpSync {
                needsFollowUpSync = false
                Task { @MainActor [weak self] in
                    await self?.performSync(context: context, silent: true)
                }
            }
        }

        var isStale = false
        let folderURL: URL
        do {
            folderURL = try URL(
                resolvingBookmarkData: bookmark,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
        } catch {
            lastStatusIsError = true
            lastStatusMessage = "Sync-Ordner nicht mehr erreichbar – bitte neu auswählen."
            return
        }

        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer { if accessed { folderURL.stopAccessingSecurityScopedResource() } }

        if isStale {
            if let refreshed = try? folderURL.bookmarkData(options: [.minimalBookmark], includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(refreshed, forKey: Keys.folderBookmark)
            }
        }

        do {
            let ownFileName = "\(filePrefix)\(thisDeviceID).json"
            let prefix = filePrefix

            // 1. Read peer device snapshots off the MainActor via NSFileCoordinator (including .icloud placeholders)
            let peerPayloads = try await Task.detached(priority: .utility) { () -> [Data] in
                let fm = FileManager.default
                let contents = try fm.contentsOfDirectory(
                    at: folderURL,
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: []
                )
                var loaded: [Data] = []
                var seenURLs = Set<URL>()
                for rawURL in contents {
                    let rawName = rawURL.lastPathComponent
                    let targetURL: URL
                    let effectiveName: String
                    if rawName.hasPrefix(".\(prefix)") && rawName.hasSuffix(".json.icloud") {
                        let stripped = String(rawName.dropFirst(1).dropLast(".icloud".count))
                        effectiveName = stripped
                        targetURL = folderURL.appendingPathComponent(stripped)
                        try? fm.startDownloadingUbiquitousItem(at: targetURL)
                    } else {
                        effectiveName = rawName
                        targetURL = rawURL
                    }
                    guard effectiveName.hasPrefix(prefix),
                          effectiveName.hasSuffix(".json"),
                          effectiveName != ownFileName,
                          seenURLs.insert(targetURL).inserted else { continue }

                    var readError: NSError?
                    var fileData: Data?
                    let coordinator = NSFileCoordinator()
                    coordinator.coordinate(readingItemAt: targetURL, options: [], error: &readError) { coordURL in
                        fileData = try? Data(contentsOf: coordURL)
                    }
                    if let err = readError {
                        throw err
                    }
                    if let data = fileData {
                        loaded.append(data)
                    }
                }
                return loaded
            }.value

            var importedSleeps = 0
            var importedActs = 0
            var importedEvents = 0
            var importedMemories = 0
            var deletedCount = 0

            // SwiftData merge stays strictly on MainActor
            for data in peerPayloads {
                let report = try AppBackupManager.importBackup(from: data, context: context)
                importedSleeps += report.importedSleeps
                importedActs += report.importedActivities
                importedEvents += report.importedEvents
                importedMemories += report.importedMemories
                deletedCount += report.deletedCount
            }

            // 2. Encode snapshot on MainActor, then write back off the MainActor via NSFileCoordinator
            let exportData = try AppBackupManager.exportBackupData(context: context)
            let ownFileURL = folderURL.appendingPathComponent(ownFileName)

            try await Task.detached(priority: .utility) {
                var writeError: NSError?
                var innerWriteError: Error?
                let writeCoord = NSFileCoordinator()
                writeCoord.coordinate(writingItemAt: ownFileURL, options: .forReplacing, error: &writeError) { coordURL in
                    do {
                        try exportData.write(to: coordURL, options: .atomic)
                    } catch {
                        innerWriteError = error
                    }
                }
                if let err = writeError ?? innerWriteError {
                    throw err
                }
            }.value

            let now = Date()
            lastSyncDate = now
            defaults.set(now.timeIntervalSince1970, forKey: Keys.lastSyncDate)
            lastStatusIsError = false

            let totalNew = importedSleeps + importedActs + importedEvents + importedMemories
            if totalNew > 0 || deletedCount > 0 {
                var parts: [String] = []
                if totalNew > 0 {
                    parts.append("\(importedSleeps) Nächte, \(importedActs) Aktivitäten, \(importedEvents) Ereignisse, \(importedMemories) KI-Fakten übernommen")
                }
                if deletedCount > 0 {
                    parts.append("\(deletedCount) gelöschte Einträge entfernt")
                }
                lastStatusMessage = "Sync erfolgreich: \(parts.joined(separator: " · "))."
            } else {
                lastStatusMessage = "Alles aktuell (mit \(folderName ?? "Sync-Ordner") abgeglichen)."
            }
        } catch {
            lastStatusIsError = true
            lastStatusMessage = "Sync-Fehler: \(error.localizedDescription)"
        }
    }
}
