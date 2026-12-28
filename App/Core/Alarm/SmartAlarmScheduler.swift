import Foundation
import UserNotifications
import H10Analysis

/// Schedules staggered local iOS backup alarm notifications at the latest target wake time,
/// and fires an immediate `timeSensitive` notification when an early smart trigger occurs
/// while the app is in the background (fallback in case iOS blocks background audio activation).
@MainActor
final class SmartAlarmScheduler {
    private static let idPrefix = "h10.smartalarm.backup."
    private static let immediateID = "h10.smartalarm.immediate"
    private static let backupOffsetsSeconds: [TimeInterval] = [0, 60, 120]

    private var scheduleTask: Task<Void, Never>?
    private var scheduleGeneration: UInt64 = 0

    func requestAuthorizationIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func scheduleBackupAlarms(for targetDate: Date) {
        cancelBackupAlarms()
        scheduleGeneration &+= 1
        let generation = scheduleGeneration

        scheduleTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard !Task.isCancelled, self.scheduleGeneration == generation else { return }
            if settings.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            guard !Task.isCancelled, self.scheduleGeneration == generation else { return }

            let updatedSettings = await center.notificationSettings()
            guard !Task.isCancelled, self.scheduleGeneration == generation else { return }
            guard updatedSettings.authorizationStatus == .authorized
                    || updatedSettings.authorizationStatus == .provisional
                    || updatedSettings.authorizationStatus == .ephemeral else {
                return
            }

            let now = Date()
            for (idx, offset) in Self.backupOffsetsSeconds.enumerated() {
                guard !Task.isCancelled, self.scheduleGeneration == generation else { return }
                let fireDate = targetDate.addingTimeInterval(offset)
                let interval = fireDate.timeIntervalSince(now)
                guard interval > 2.0 else { continue }

                let content = UNMutableNotificationContent()
                content.title = "Guten Morgen – Sanfter Wecker"
                content.body = idx == 0
                    ? "Deine Zielzeit ist erreicht. Tippe zum Aufwachen und Auswerten deiner Nacht."
                    : "Wecker-Erinnerung: Zeit zum Aufstehen."
                content.sound = .default
                content.interruptionLevel = .timeSensitive

                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
                let request = UNNotificationRequest(
                    identifier: "\(Self.idPrefix)\(idx)",
                    content: content,
                    trigger: trigger
                )
                guard !Task.isCancelled, self.scheduleGeneration == generation else { return }
                try? await center.add(request)
            }
        }
    }

    /// Fires an immediate time-sensitive notification when the live smart alarm triggers
    /// while the app is not in the foreground.
    func fireImmediateWakeNotification(reason: SmartAlarmTriggerReason) {
        let content = UNMutableNotificationContent()
        content.title = "Guten Morgen – Sanfter Wecker"
        content.body = "\(reason.displayName) erkannt. Tippe zum Aufwachen und Auswerten deiner Nacht."
        content.sound = .default
        content.interruptionLevel = .timeSensitive

        let request = UNNotificationRequest(
            identifier: Self.immediateID,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { _ in }
    }

    func cancelBackupAlarms() {
        scheduleGeneration &+= 1
        scheduleTask?.cancel()
        scheduleTask = nil
        var ids = Self.backupOffsetsSeconds.indices.map { "\(Self.idPrefix)\($0)" }
        ids.append(Self.immediateID)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
}
