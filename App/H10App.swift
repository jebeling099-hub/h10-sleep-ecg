import SwiftUI
import SwiftData
import UIKit
import UserNotifications

final class H10AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Ensure foreground rhythm alerts and smart-alarm notifications are presented as banners/sounds.
        UNUserNotificationCenter.current().delegate = self
        // Eagerly initialize AppEngine & PolarH10Manager on launch so CoreBluetooth background
        // state restoration receives its CBCentralManager immediately even without a foreground scene.
        MainActor.assumeIsolated {
            _ = AppEngine.shared
        }
        return true
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let id = response.notification.request.identifier
        Task { @MainActor in
            if id.contains("alarm") || id.contains("wake") {
                AppRouter.shared.selectedTab = .sleep
            } else {
                AppRouter.shared.selectedTab = .live
            }
        }
        completionHandler()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }
}

@main
struct H10App: App {
    @UIApplicationDelegateAdaptor(H10AppDelegate.self) private var appDelegate
    private let themeManager = AppThemeManager.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .tint(themeManager.accentTint)
                .preferredColorScheme(themeManager.preferredColorScheme)
                .modelContainer(AppEngine.shared.modelContainer)
        }
    }
}
