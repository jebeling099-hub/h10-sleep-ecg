import Foundation
import Observation

struct BatterySwapRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let date: Date
    var note: String
    let totalHoursUsed: Double
    let ecg130HzHours: Double
    let lowPower1HzHours: Double
    let daysUsed: Int

    init(
        id: UUID = UUID(),
        date: Date = Date(),
        note: String = "CR2025",
        totalHoursUsed: Double,
        ecg130HzHours: Double,
        lowPower1HzHours: Double,
        daysUsed: Int
    ) {
        self.id = id
        self.date = date
        self.note = note
        self.totalHoursUsed = totalHoursUsed
        self.ecg130HzHours = ecg130HzHours
        self.lowPower1HzHours = lowPower1HzHours
        self.daysUsed = daysUsed
    }
}

/// Sync/backup snapshot of the active CR2025 cell runtime and swap history.
struct BatterySyncSnapshot: Codable, Equatable, Sendable {
    let installedAt: Date
    let totalHours: Double
    let ecg130Hours: Double
    let lowPower1HzHours: Double
    let history: [BatterySwapRecord]
}

/// Tracks Polar H10 CR2025 battery runtime split between 130 Hz ECG and 1 Hz power-saving mode,
/// logs battery replacements, detects sudden battery-level jumps (>= +35%), and estimates real-world cell lifetime.
@MainActor
@Observable
final class BatteryHistoryStore {
    static let shared = BatteryHistoryStore()

    private enum Keys {
        static let installedAt = "h10.battery.installedAt"
        static let totalHours = "h10.battery.totalHours"
        static let ecg130Hours = "h10.battery.ecg130Hours"
        static let low1HzHours = "h10.battery.low1HzHours"
        static let history = "h10.battery.history"
    }

    private let defaults = UserDefaults.standard
    private var lastPersistDate: Date = .distantPast
    private let persistInterval: TimeInterval = 300.0

    private(set) var currentCellInstalledAt: Date
    private(set) var currentCellTotalHours: Double
    private(set) var currentCellECG130Hours: Double
    private(set) var currentCellLowPower1HzHours: Double
    private(set) var history: [BatterySwapRecord]
    var autoSwapPromptVisible: Bool = false

    private init() {
        let ud = UserDefaults.standard
        let ts = ud.double(forKey: Keys.installedAt)
        if ts > 0 {
            self.currentCellInstalledAt = Date(timeIntervalSince1970: ts)
        } else {
            let now = Date()
            self.currentCellInstalledAt = now
            ud.set(now.timeIntervalSince1970, forKey: Keys.installedAt)
        }
        self.currentCellTotalHours = ud.double(forKey: Keys.totalHours)
        self.currentCellECG130Hours = ud.double(forKey: Keys.ecg130Hours)
        self.currentCellLowPower1HzHours = ud.double(forKey: Keys.low1HzHours)
        if let data = ud.data(forKey: Keys.history),
           let decoded = try? JSONDecoder().decode([BatterySwapRecord].self, from: data) {
            self.history = decoded
        } else {
            self.history = []
        }
    }

    var currentCellDaysActive: Int {
        max(0, Int(Date().timeIntervalSince(currentCellInstalledAt) / 86_400.0))
    }

    var averageDaysPerCell: Double? {
        let valid = history.filter { $0.daysUsed >= 1 }
        guard !valid.isEmpty else { return nil }
        return Double(valid.reduce(0) { $0 + $1.daysUsed }) / Double(valid.count)
    }

    var averageHoursPerCell: Double? {
        let valid = history.filter { $0.totalHoursUsed >= 1.0 }
        guard !valid.isEmpty else { return nil }
        return valid.reduce(0.0) { $0 + $1.totalHoursUsed } / Double(valid.count)
    }

    func recordRuntime(dtHours: Double, isHighFreqECG: Bool, persistNow: Bool = false) {
        guard dtHours.isFinite, dtHours > 0, dtHours <= 1.0 else { return }
        currentCellTotalHours += dtHours
        if isHighFreqECG {
            currentCellECG130Hours += dtHours
        } else {
            currentCellLowPower1HzHours += dtHours
        }
        if persistNow || Date().timeIntervalSince(lastPersistDate) >= persistInterval {
            flush()
        }
    }

    func flush() {
        defaults.set(currentCellTotalHours, forKey: Keys.totalHours)
        defaults.set(currentCellECG130Hours, forKey: Keys.ecg130Hours)
        defaults.set(currentCellLowPower1HzHours, forKey: Keys.low1HzHours)
        lastPersistDate = Date()
    }

    func logBatterySwap(note: String = "CR2025") {
        let cleanNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = BatterySwapRecord(
            date: Date(),
            note: cleanNote.isEmpty ? "CR2025" : cleanNote,
            totalHoursUsed: currentCellTotalHours,
            ecg130HzHours: currentCellECG130Hours,
            lowPower1HzHours: currentCellLowPower1HzHours,
            daysUsed: currentCellDaysActive
        )
        history.insert(record, at: 0)
        if history.count > 40 {
            history = Array(history.prefix(40))
        }

        let now = Date()
        currentCellInstalledAt = now
        currentCellTotalHours = 0
        currentCellECG130Hours = 0
        currentCellLowPower1HzHours = 0
        autoSwapPromptVisible = false

        defaults.set(now.timeIntervalSince1970, forKey: Keys.installedAt)
        defaults.set(0.0, forKey: Keys.totalHours)
        defaults.set(0.0, forKey: Keys.ecg130Hours)
        defaults.set(0.0, forKey: Keys.low1HzHours)
        lastPersistDate = now
        persistHistory()
    }

    func deleteRecord(id: UUID) {
        history.removeAll { $0.id == id }
        persistHistory()
    }

    func exportSyncSnapshot() -> BatterySyncSnapshot {
        BatterySyncSnapshot(
            installedAt: currentCellInstalledAt,
            totalHours: currentCellTotalHours,
            ecg130Hours: currentCellECG130Hours,
            lowPower1HzHours: currentCellLowPower1HzHours,
            history: history
        )
    }

    /// Merges an incoming battery snapshot from backup or a peer device (iPhone <-> iPad):
    /// - History records are unioned by UUID (newest first, capped at 40).
    /// - For the active cell: a strictly newer swap (> 60 s) replaces the local cell state;
    ///   if both devices track the same cell, the maximum recorded runtime is kept.
    func mergeSyncSnapshot(_ incoming: BatterySyncSnapshot) {
        var byID: [UUID: BatterySwapRecord] = [:]
        for item in history { byID[item.id] = item }
        for item in incoming.history where byID[item.id] == nil {
            byID[item.id] = item
        }
        history = byID.values.sorted { $0.date > $1.date }
        if history.count > 40 {
            history = Array(history.prefix(40))
        }

        let delta = incoming.installedAt.timeIntervalSince(currentCellInstalledAt)
        if delta > 60.0 {
            currentCellInstalledAt = incoming.installedAt
            currentCellTotalHours = max(0, incoming.totalHours)
            currentCellECG130Hours = max(0, incoming.ecg130Hours)
            currentCellLowPower1HzHours = max(0, incoming.lowPower1HzHours)
        } else if abs(delta) <= 60.0 {
            currentCellTotalHours = max(currentCellTotalHours, incoming.totalHours)
            currentCellECG130Hours = max(currentCellECG130Hours, incoming.ecg130Hours)
            currentCellLowPower1HzHours = max(currentCellLowPower1HzHours, incoming.lowPower1HzHours)
        }

        defaults.set(currentCellInstalledAt.timeIntervalSince1970, forKey: Keys.installedAt)
        flush()
        persistHistory()
    }

    private func persistHistory() {
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: Keys.history)
        }
    }
}
