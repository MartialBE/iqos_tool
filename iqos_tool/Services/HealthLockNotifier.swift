#if os(iOS)
import Foundation
import UserNotifications

/// Tells the user when a health lock is due to end.
///
/// The app can only unlock the device while it can reach it, so the notification is
/// not decoration: it is the prompt that gets the app opened while the device is in
/// range, and the reason a lock cannot be forgotten silently.
enum HealthLockNotifier {
    private static var identifier: (String) -> String {
        { deviceID in "healthlock.\(deviceID)" }
    }

    static func requestAuthorizationIfNeeded() {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .notDetermined else { return }
            center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    static func schedule(deviceID: String, deviceName: String, deadline: Date) {
        requestAuthorizationIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Health lock finished")
        content.body = String(
            localized: "Open IQ Tool so it can unlock \(deviceName). The app can only unlock the device while it can reach it."
        )
        content.sound = .default

        let interval = max(deadline.timeIntervalSinceNow, 1)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(
            identifier: identifier(deviceID),
            content: content,
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                print("[IQOS] Health lock notification not scheduled: \(error.localizedDescription)")
            }
        }
    }

    static func cancel(deviceID: String) {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [identifier(deviceID)])
    }
}
#endif
