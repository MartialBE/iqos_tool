#if os(iOS)
import BackgroundTasks
import Foundation

/// Best-effort background reading.
///
/// Two mechanisms exist, and neither is a timer:
/// 1. A **pending connection** per known device. With the `bluetooth-central`
///    background mode iOS holds the connect while the app is suspended and wakes it
///    when the peripheral shows up. The IQOS only advertises while it is awake, so
///    in practice the app wakes when the device is being used or charged.
/// 2. **`BGAppRefreshTask`**, which iOS schedules opportunistically - minutes, an
///    hour, or not at all if the user rarely opens the app. It is a nudge, not a
///    guarantee, and the UI must say so rather than promise "every 15 minutes".
enum BackgroundRefresh {
    static let taskIdentifier = "iqos-tool.iqos-tool.refresh"

    /// Whether the system accepted the handler.
    ///
    /// A re-signed build is rejected outright - `not advertised in the application's
    /// Info.plist`, whatever the bundle actually contains - and submitting a request it
    /// has already refused only adds another system error plus our own warning on every
    /// trip to the background.
    private(set) static var isAvailable = false

    /// Register the handler. Must run before `application(_:didFinishLaunching)`.
    ///
    /// Registration needs the identifier in `BGTaskSchedulerPermittedIdentifiers` and
    /// the `fetch` background mode; without both it quietly returns false and the
    /// task never runs, which is why this reports back instead of swallowing it.

    @discardableResult
    static func register(manager: DeviceManager) -> Bool {
        let accepted = BGTaskScheduler.shared.register(forTaskWithIdentifier: taskIdentifier, using: nil) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            handle(refreshTask, manager: manager)
        }
        isAvailable = accepted
        return accepted
    }

    /// Ask for the next opportunistic wake-up. Returns why it did not work, if it
    /// did not.
    static func schedule(earliestAfter seconds: TimeInterval = 20 * 60) -> String? {
        // Nothing to ask for. The armed pending connections are what actually wake the
        // app; this path is a bonus when the build is properly signed.
        guard isAvailable else { return nil }
        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: seconds)
        do {
            try BGTaskScheduler.shared.submit(request)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func cancel() {
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
    }

    private static func handle(_ task: BGAppRefreshTask, manager: DeviceManager) {
        // Always re-arm: a task that never reschedules itself is a task that never
        // runs again.
        schedule()

        let work = Task { @MainActor in
            await manager.backgroundPass()
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = {
            // iOS is about to suspend us: drop the work, keep whatever was recorded.
            work.cancel()
        }
    }
}
#endif
