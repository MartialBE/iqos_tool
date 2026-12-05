import Foundation

/// When a link may be opened, and when a drop is not the device's fault.
///
/// The diagnostics behind these rules: writing the lock flag makes the device tear
/// the link down within seconds (5 of 5 unlocks), and it then refuses connections for
/// three to five minutes. Treating that window as a failure is what turned one lock
/// into an afternoon of 20-second timeouts, so the app needs to recognise it rather
/// than retry into it.
///
/// Kept as pure functions in `Domain/` so the boundaries are testable without a
/// device, and so the numbers live in one place instead of a `Date()` comparison
/// buried in the manager.
enum LinkPolicy {
    /// How long after a lock write a failure still counts as "the device is
    /// rebuilding its link". The observed worst case was 19 s; five minutes is the
    /// recovery time of a clean drop, which is what the device needs here.
    static let rebuildWindow: TimeInterval = 120

    /// How long to leave the device alone once that window is recognised.
    ///
    /// The fastest the device came back after a lock-driven drop in the diagnostics
    /// was 3 min 00 s, so a retry sooner than five minutes is wasted.
    static let rebuildDelay: TimeInterval = 300

    /// Whether a failure now belongs to the window a lock write opened.
    ///
    /// A device with no recorded write is never in it: a fresh install and a device
    /// that has not been locked must fail normally.
    static func isRebuilding(afterLockWrite wroteAt: Date?, now: Date = Date()) -> Bool {
        guard let wroteAt else { return false }
        let elapsed = now.timeIntervalSince(wroteAt)
        return elapsed >= 0 && elapsed < rebuildWindow
    }

    /// Whether a finished pass should hand the device back as a pending connection.
    ///
    /// Only while the app is in the background: there, a pending connect is how iOS
    /// wakes the app when the device appears, and it costs nothing. In the foreground
    /// the refresh loop is the better poll, and an armed attempt would make the next
    /// read adopt a connect it never issued.
    static func shouldArmAfterPass(
        backgroundRefreshEnabled: Bool,
        autoRefreshEnabled: Bool,
        isBackground: Bool
    ) -> Bool {
        backgroundRefreshEnabled && autoRefreshEnabled && isBackground
    }
}
