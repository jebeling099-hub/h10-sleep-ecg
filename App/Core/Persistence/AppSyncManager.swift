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

    private(set) var deletedSleepIDs: Set<UUID>
    private(set) var deletedActivityIDs: Set<UUID>
    private(set) var deletedEventIDs: Set<UUID>
    private(set) var deletedShoeIDs: Set<UUID>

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

        self.deletedSleepIDs = Self.loadUUIDSet(from: ud, key: Keys.deletedSleeps)
        self.deletedActivityIDs = Self.loadUUIDSet(from: ud, key: Keys.deletedActivities)
        self.deletedEventIDs = Self.loadUUIDSet(from: ud, key: Keys.deletedEvents)
        self.deletedShoeIDs = Self.loadUUIDSet(from: ud, key: Keys.deletedShoes)
    }

    // MARK: - Tombstone Management

    func recordDeletedSleep(_ id: UUID, linkedEventIDs: [UUID] = [], context: ModelContext) {
        deletedSleepIDs.insert(id)
        for evID in linkedEventIDs { deletedEventIDs.insert(evID) }
        persistTombstones()
        syncIfConfigured(context: context, silent: true)
    }

    func recordDeletedActivity(_ id: UUID, linkedEventIDs: [UUID] = [], context: ModelContext) {
        deletedActivityIDs.insert(id)
        for evID in linkedEventIDs { deletedEventIDs.insert(evID) }
        persistTombstones()
        syncIfConfigured(context: context, silent: true)
    }

    func recordDeletedEvent(_ id: UUID, context: ModelContext) {
        deletedEventIDs.insert(id)
        persistTombstones()
        syncIfConfigured(context: context, silent: true)
    }

    func recordDeletedShoe(_ id: UUID, context: ModelContext) {
        deletedShoeIDs.insert(id)
        persistTombstones()
        syncIfConfigured(context: context, silent: true)
    }

    func mergeTombstones(sleeps: [UUID], activities: [UUID], events: [UUID], shoes: [UUID]) {
        var changed = false
        for id in sleeps where deletedSleepIDs.insert(id).inserted { changed = true }
        for id in activities where deletedActivityIDs.insert(id).inserted { changed = true }
        for id in events where deletedEventIDs.insert(id).inserted { changed = true }
        for id in shoes where deletedShoeIDs.insert(id).inserted { changed = true }
        if changed {
            persistTombstones()
        }
    }

    private func persistTombstones() {
        Self.saveUUIDSet(deletedSleepIDs, to: defaults, key: Keys.deletedSleeps, limit: maxTombstonesPerType)
        Self.saveUUIDSet(deletedActivityIDs, to: defaults, key: Keys.deletedActivities, limit: maxTombstonesPerType)
        Self.saveUUIDSet(deletedEventIDs, to: defaults, key: Keys.deletedEvents, limit: maxTombstonesPerType)
        Self.saveUUIDSet(deletedShoeIDs, to: defaults, key: Keys.deletedShoes, limit: maxTombstonesPerType)
    }

    private static func loadUUIDSet(from defaults: UserDefaults, key: String) -> Set<UUID> {
        let strings = defaults.stringArray(forKey: key) ?? []
        return Set(strings.compactMap { UUID(uuidString: $0) })
    }

    private static func saveUUIDSet(_ set: Set<UUID>, to defaults: UserDefaults, key: String, limit: Int) {
        var strings = set.map(\.uuidString)
        if strings.count > limit {
            strings = Array(strings.suffix(limit))
        }
        defaults.set(strings, forKey: key)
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
        Task { @MainActor in
            await performSync(context: context, silent: silent)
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
                Task { @MainActor in
                    await self.performSync(context: context, silent: true)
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
            // 1. Pull & merge peer device snapshots from the shared folder first (including tombstones)
            let fm = FileManager.default
            let contents = try fm.contentsOfDirectory(
                at: folderURL,
                includingPropertiesForKeys: [.contentModificationDateKey],
                options: [.skipsHiddenFiles]
            )

            let ownFileName = "\(filePrefix)\(thisDeviceID).json"
            var importedSleeps = 0
            var importedActs = 0
            var importedEvents = 0
            var importedMemories = 0
            var deletedCount = 0

            for fileURL in contents {
                let name = fileURL.lastPathComponent
                guard name.hasPrefix(filePrefix),
                      name.hasSuffix(".json"),
                      name != ownFileName else { continue }

                var readError: NSError?
                var fileData: Data?
                let coordinator = NSFileCoordinator()
                coordinator.coordinate(readingItemAt: fileURL, options: [], error: &readError) { coordURL in
                    fileData = try? Data(contentsOf: coordURL)
                }
                if let err = readError {
                    throw err
                }
                guard let data = fileData else { continue }

                let report = try AppBackupManager.importBackup(from: data, context: context)
                importedSleeps += report.importedSleeps
                importedActs += report.importedActivities
                importedEvents += report.importedEvents
                importedMemories += report.importedMemories
                deletedCount += report.deletedCount
            }

            // 2. Write this device's merged snapshot (including latest tombstones) back to the shared folder
            let exportData = try AppBackupManager.exportBackupData(context: context)
            let ownFileURL = folderURL.appendingPathComponent(ownFileName)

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
