import Foundation
import UserNotifications

/// Schedules staggered local iOS backup alarm notifications at the latest target wake time.
/// Guarantees the user is still woken up on time even if iOS suspends/terminates the app
/// or the Polar H10 disconnects overnight. Automatically cancelled when the live smart alarm fires.
@MainActor
final class SmartAlarmScheduler {
    private static let idPrefix = "h10.smartalarm.backup."
    private static let backupOffsetsSeconds: [TimeInterval] = [0, 60, 120]

    func requestAuthorizationIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func scheduleBackupAlarms(for targetDate: Date) {
        cancelBackupAlarms()
        requestAuthorizationIfNeeded()

        let center = UNUserNotificationCenter.current()
        let now = Date()

        for (idx, offset) in Self.backupOffsetsSeconds.enumerated() {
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
            center.add(request) { _ in }
        }
    }

    func cancelBackupAlarms() {
        let ids = Self.backupOffsetsSeconds.indices.map { "\(Self.idPrefix)\($0)" }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }
}
