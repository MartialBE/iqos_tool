import ActivityKit
import Foundation

/// The health lock, as the Lock Screen and the Dynamic Island draw it.
///
/// A lock is a countdown to a moment that is already known when it starts, so the activity
/// carries the deadlines and nothing else: `Text(timerInterval:)` lets the system tick the
/// countdown while the app is suspended, and the activity is dismissed at the last deadline
/// without anything having to wake up to end it.
///
/// Nothing here is localised on purpose. A lock symbol, a device name and a clock are the
/// whole message, and a widget extension would otherwise need its own string catalog.
struct HealthLockAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// One entry per locked device, soonest first.
        var locks: [Lock]

        var nextDeadline: Date? { locks.map(\.deadline).min() }
        var latestDeadline: Date? { locks.map(\.deadline).max() }
    }

    struct Lock: Codable, Hashable, Identifiable {
        var deviceID: String
        var deviceName: String
        var deadline: Date
        /// The device's position in the app's list, which is what picks its colour. Carried in
        /// the payload because the extension has no list of its own to count.
        var colorIndex: Int = 0

        var id: String { deviceID }
    }
}
