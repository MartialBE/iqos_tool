#if os(iOS)
import Foundation
import UserNotifications

/// Tells the user when a health lock is due to end.
///
/// The app can only unlock the device while it can reach it, so this is not
/// decoration: it is the prompt that gets the app opened while the device is in
/// range, and the reason a lock cannot be forgotten silently.
enum HealthLockNotifier {
    /// What the user is told when a lock lifts.
    ///
    /// Written as an instruction, not a status report: the lock does not unlock by
    /// itself, it unlocks when the app can reach the device again.
    private static var notificationTitle: String {
        String(localized: "Health lock finished")
    }

    private static func notificationBody(deviceName: String) -> String {
        String(localized: "Pick up \(deviceName) to unlock it. The app can only unlock it while it can reach it.")
    }

    private static func identifier(_ deviceID: String) -> String {
        "healthlock.\(deviceID)"
    }

    /// Current permission, without prompting.
    static func authorizationStatus() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// Ask, and say whether notifications can now be delivered.
    ///
    /// Called when the user turns the health lock on, never from inside the scheduling
    /// path: a prompt raised while arming a notification loses that notification,
    /// because `requestAuthorization` is answered after `add` has already given up.
    @discardableResult
    static func requestAuthorization() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .denied:
            return false
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        @unknown default:
            return false
        }
    }

    static func schedule(deviceID: String, deviceName: String, deadline: Date) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()

        // Nothing to arm if the user said no. Say so once rather than pretending.
        guard settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral else {
            print("[IQOS] Health lock notification skipped: authorization \(settings.authorizationStatus.rawValue)")
            return
        }

        let content = UNMutableNotificationContent()
        content.title = notificationTitle
        content.body = notificationBody(deviceName: deviceName)
        content.sound = .default

        let interval = max(deadline.timeIntervalSinceNow, 1)
        let request = UNNotificationRequest(
            identifier: identifier(deviceID),
            content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        )
        do {
            try await center.add(request)
        } catch {
            print("[IQOS] Health lock notification not scheduled: \(error.localizedDescription)")
        }
    }

    static func cancel(deviceID: String) {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [identifier(deviceID)])
    }
}
#endif
