#if os(iOS)
import Foundation
import UserNotifications

/// Shows the app's own notifications while the app is open.
///
/// iOS delivers a notification to the app instead of the screen when it arrives in the
/// foreground, so a lock that lifts while the user is looking at the device page would
/// otherwise be announced by nothing at all. There is no delegate by default, which is
/// the other half of why the first lock felt silent.
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()

    /// Install as the center's delegate. Must happen before the app finishes launching,
    /// or a notification delivered at launch is dropped.
    static func install() {
        UNUserNotificationCenter.current().delegate = shared
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // The body is the instruction, so it has to be visible: banner plus sound, and
        // the list entry for whoever opens the app a minute later.
        [.banner, .list, .sound]
    }
}
#endif
