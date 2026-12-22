import Foundation
import SwiftData
import Observation

/// Entitlement-free automatic iPhone <-> iPad sync via a user-selected shared folder
/// (e.g. `iCloud Drive/H10Sync`). Works 100% with Sideloadly / free Apple IDs where
/// CloudKit entitlements are unavailable.
///
/// Each device writes its own snapshot file (`h10_sync_<deviceID>.json`) via
/// `NSFileCoordinator` so devices never overwrite each other, and safely merges
/// incoming records from peer devices using `AppBackupManager`'s UUID deduplication.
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
    }

    private let defaults = UserDefaults.standard
    private let filePrefix = "h10_sync_"

    private(set) var folderName: String?
    private(set) var lastSyncDate: Date?
    private(set) var isSyncing: Bool = false
    private(set) var lastStatusMessage: String?
    private(set) var lastStatusIsError: Bool = false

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
        self.folderName = defaults.string(forKey: Keys.folderName)
        let autoObj = defaults.object(forKey: Keys.autoSyncEnabled)
        self.autoSyncEnabled = autoObj == nil ? true : defaults.bool(forKey: Keys.autoSyncEnabled)
        let ts = defaults.double(forKey: Keys.lastSyncDate)
        self.lastSyncDate = ts > 0 ? Date(timeIntervalSince1970: ts) : nil
    }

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
        Task { @MainActor in
            await performSync(context: context, silent: silent)
        }
    }

    func performSync(context: ModelContext, silent: Bool = false) async {
        guard !isSyncing else { return }
        guard let bookmark = defaults.data(forKey: Keys.folderBookmark) else {
            if !silent {
                lastStatusIsError = true
                lastStatusMessage = "Kein Sync-Ordner ausgewählt."
            }
            return
        }

        isSyncing = true
        defer { isSyncing = false }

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
            // 1. Pull & merge peer device snapshots from the shared folder first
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
            }

            // 2. Write this device's merged snapshot back to the shared folder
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
            if totalNew > 0 {
                lastStatusMessage = "Sync erfolgreich: \(importedSleeps) Nächte, \(importedActs) Aktivitäten, \(importedEvents) Ereignisse, \(importedMemories) KI-Fakten übernommen."
            } else {
                lastStatusMessage = "Alles aktuell (mit \(folderName ?? "Sync-Ordner") abgeglichen)."
            }
        } catch {
            lastStatusIsError = true
            lastStatusMessage = "Sync-Fehler: \(error.localizedDescription)"
        }
    }
}
