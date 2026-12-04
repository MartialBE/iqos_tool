import Foundation

/// How long to wait before trying a device again after it could not be reached.
///
/// Only the foreground poll uses this. A pending connection armed in the background
/// costs nothing and is how iOS wakes the app, so it is never backed off and never
/// cancelled: a device that is asleep is not a failure, it is asleep.
///
/// Doubles from `first` on every consecutive failure up to `cap`. With one device in
/// a pocket and one on a desk, the one on the desk is usually out of range; probing
/// it every minute bought nothing and cost a 20-second connect each time.
struct RetrySchedule: Equatable, Sendable {
    static let first: TimeInterval = 60
    static let cap: TimeInterval = 300

    /// Consecutive failures since the last successful read.
    private(set) var failures: Int = 0

    var isHealthy: Bool { failures == 0 }

    /// How long to leave a device alone after the link dropped, before arming a new
    /// pending connect.
    ///
    /// Not the same dial as the poll above. Re-connecting into a link the device has
    /// just torn down is what leaves an IQOS unable to finish pairing - it then needs
    /// the four-second power-button reset before any phone can read it again.
    static func reconnectCooldown(afterDisconnects disconnects: Int) -> TimeInterval {
        guard disconnects > 0 else { return 0 }
        let exponent = min(disconnects - 1, 8)
        return min(15 * pow(2, Double(exponent)), cap)
    }

    /// Delay before the next attempt, given the failures so far.
    static func delay(afterFailures failures: Int) -> TimeInterval {
        guard failures > 0 else { return 0 }
        let exponent = min(failures - 1, 8)
        return min(first * pow(2, Double(exponent)), cap)
    }

    /// Record a failure and return how long the next attempt should wait.
    @discardableResult
    mutating func registerFailure() -> TimeInterval {
        failures = min(failures + 1, 9)
        return Self.delay(afterFailures: failures)
    }

    mutating func registerSuccess() {
        failures = 0
    }
}
