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

    /// The reminder for the moment the lock lifts.
    private static func identifier(_ deviceID: String) -> String {
        "healthlock.\(deviceID)"
    }

    /// When each armed reminder is due.
    ///
    /// A `UNTimeIntervalNotificationTrigger` reports the interval it was created with,
    /// not what is left, so the diagnostics export read ninety seconds long. The target
    /// date is kept here instead.
    private static let dueDates = DueDateBox()

    final class DueDateBox: @unchecked Sendable {
        private let lock = NSLock()
        private var dates: [String: Date] = [:]

        func set(_ date: Date?, for key: String) {
            lock.lock(); defer { lock.unlock() }
            dates[key] = date
        }

        func date(for key: String) -> Date? {
            lock.lock(); defer { lock.unlock() }
            return dates[key]
        }
    }

    /// The confirmation that a lock has just started. Separate, so cancelling the
    /// deadline reminder cannot delete a message that already served its purpose.
    private static func confirmationIdentifier(_ deviceID: String) -> String {
        "healthlock.\(deviceID).started"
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
            dueDates.set(deadline, for: identifier(deviceID))
        } catch {
            print("[IQOS] Health lock notification not scheduled: \(error.localizedDescription)")
        }
    }

    /// Say that the lock started.
    ///
    /// The deadline reminder only speaks in 45 minutes, so arming a lock looked like
    /// nothing had happened at all - no banner, no entry in the notification list. This
    /// is delivered immediately and names the time it lifts, so the first thing the
    /// user sees after a stick is the lock they asked for.
    static func announceLockStarted(deviceID: String, deviceName: String, deadline: Date) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral else {
            print("[IQOS] Lock confirmation skipped: authorization \(settings.authorizationStatus.rawValue)")
            return
        }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Health lock on")
        content.body = String(
            localized: "\(deviceName) is locked until \(deadline.formatted(date: .omitted, time: .shortened)). The app will tell you when to pick it up."
        )
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: confirmationIdentifier(deviceID),
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
        } catch {
            print("[IQOS] Lock confirmation not delivered: \(error.localizedDescription)")
        }
    }

    /// The confirmation that the device really is unlocked.
    ///
    /// The deadline reminder can only say the window is over: by the time it fires the app
    /// may have been suspended for an hour, and an IQOS that is asleep cannot be told
    /// anything. This one is sent by the first pass that actually reaches the device, so it
    /// is the message that says the device will heat again.
    static func announceUnlocked(deviceID: String, deviceName: String) async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
            || settings.authorizationStatus == .ephemeral else {
            print("[IQOS] Unlock confirmation skipped: authorization \(settings.authorizationStatus.rawValue)")
            return
        }

        let content = UNMutableNotificationContent()
        content.title = String(localized: "Health lock released")
        content.body = String(localized: "\(deviceName) is unlocked. It will heat again.")
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: unlockedIdentifier(deviceID),
            content: content,
            trigger: nil
        )
        do {
            try await center.add(request)
        } catch {
            print("[IQOS] Unlock confirmation not delivered: \(error.localizedDescription)")
        }
    }

    /// Its own identifier, so it neither replaces nor is replaced by the deadline reminder.
    private static func unlockedIdentifier(_ deviceID: String) -> String {
        "healthlock.\(deviceID).unlocked"
    }

    /// Whether a deadline reminder is armed right now.
    static func hasScheduledReminder(deviceID: String) async -> Bool {
        let requests = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return requests.contains { $0.identifier == identifier(deviceID) }
    }

    /// Withdraw the notification, for a lock that was released early.
    ///
    /// Only for a release the user asked for. Cancelling when the lock lifts on its own
    /// deletes the very request that was about to fire - the unlock happens at the
    /// deadline, so the two raced and the notification always lost.
    static func cancel(deviceID: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [identifier(deviceID)]
        )
        dueDates.set(nil, for: identifier(deviceID))
    }

    /// Withdraw both, for a device that was removed or a restore that replaced it.
    static func cancelAll(deviceID: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [identifier(deviceID), confirmationIdentifier(deviceID)]
        )
    }

    /// What is armed right now, for the diagnostics export: a notification that was
    /// never scheduled looks identical to one that fired silently.
    static func pending(deviceID: String) async -> String {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        let status: String
        switch settings.authorizationStatus {
        case .authorized: status = "allowed"
        case .provisional: status = "provisional"
        case .ephemeral: status = "ephemeral"
        case .denied: status = "denied"
        case .notDetermined: status = "not asked"
        @unknown default: status = "unknown(\(settings.authorizationStatus.rawValue))"
        }
        let requests = await center.pendingNotificationRequests()
        guard let request = requests.first(where: { $0.identifier == identifier(deviceID) }) else {
            return "permission \(status), nothing scheduled"
        }
        // The trigger's own interval is a fixed number captured when it was armed, so it
        // described the original wait rather than what is left. Count down from the
        // deadline instead.
        if let dateTrigger = request.trigger as? UNCalendarNotificationTrigger,
           let next = dateTrigger.nextTriggerDate() {
            return "permission \(status), fires in \(Int(max(next.timeIntervalSinceNow, 0)))s"
        }
        if let due = dueDates.date(for: request.identifier) {
            return "permission \(status), fires in \(Int(max(due.timeIntervalSinceNow, 0)))s"
        }
        if let intervalTrigger = request.trigger as? UNTimeIntervalNotificationTrigger {
            return "permission \(status), fires in \(Int(max(intervalTrigger.timeInterval, 0)))s from arming"
        }
        return "permission \(status), scheduled"
    }
}
#endif
