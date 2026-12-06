import Foundation

/// What the app knows about a scheduled "keep it locked after a stick" window.
struct HealthLockState: Codable, Equatable, Sendable {
    var deviceID: String
    var lockedAt: Date
    var unlocksAt: Date
    /// False while the lock only exists on paper (the device was unreachable).
    var isApplied: Bool

    /// Whether the window has passed.
    ///
    /// The clock is a parameter for the same reason `remaining(now:)` takes one: a
    /// property that reads `Date()` cannot be pinned to a fixed instant, so its test had
    /// to be written against whatever today happened to be and started failing on its own.
    func isExpired(now: Date = Date()) -> Bool {
        now >= unlocksAt
    }

    func remaining(now: Date = Date()) -> TimeInterval {
        max(unlocksAt.timeIntervalSince(now), 0)
    }
}

/// The arithmetic behind the health lock, kept separate from the device so it can
/// be tested without Bluetooth.
enum HealthLockPolicy {
    /// Deadline for a lock applied at `lockedAt`.
    ///
    /// The user picks the minutes; the maximum caps it, because the app can only
    /// unlock the device while it can reach it, and a device locked for a day with
    /// no way to connect would be a brick.
    static func deadline(
        lockedAt: Date,
        minutes: Int,
        maximumMinutes: Int,
        calendar: Calendar = .current
    ) -> Date {
        let clamped = min(max(minutes, 1), max(maximumMinutes, 1))
        return lockedAt.addingTimeInterval(TimeInterval(clamped * 60))
    }

    /// Whether a queued lock should still be applied at `now`.
    ///
    /// Applying a lock whose window already passed would deny the user a stick for
    /// no reason, so the lock is skipped and the pending unlock wins.
    static func shouldApplyLock(deadline: Date, now: Date = Date()) -> Bool {
        now < deadline
    }

    /// Countdown text, e.g. `12:05`.
    static func countdown(until deadline: Date, now: Date = Date()) -> String {
        let remaining = max(Int(deadline.timeIntervalSince(now)), 0)
        return String(format: "%d:%02d", remaining / 60, remaining % 60)
    }

    /// What a typed lock length means.
    ///
    /// The minutes are typed into a number pad, which can hand back nothing at all (the
    /// field was cleared), something unreadable, or a number past what the device will
    /// accept. Empty or unreadable keeps the length that was set; anything else lands
    /// inside the bounds, and a number too long for an `Int` is certainly past them.
    static func minutes(fromText text: String, current: Int, maximum: Int) -> Int {
        let digits = text.filter(\.isNumber)
        guard !digits.isEmpty else { return current }
        guard let typed = Int(digits) else { return maximum }
        return min(max(typed, 1), max(maximum, 1))
    }
}

/// Persists the lock windows, so a suspended app resumes knowing what it owes the
/// device.
final class HealthLockStore {
    static let appGroupIdentifier = "group.iqos-tool.iqos-tool"
    private static let key = "health.lock.v1"
    private let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
            ?? SharedDefaults.shared
    }

    func all() -> [HealthLockState] {
        guard let data = defaults.data(forKey: Self.key),
              let states = try? JSONDecoder().decode([HealthLockState].self, from: data) else {
            return []
        }
        return states
    }

    func state(for deviceID: String) -> HealthLockState? {
        all().first { $0.deviceID == deviceID }
    }

    @discardableResult
    func save(_ states: [HealthLockState]) -> Bool {
        guard let data = try? JSONEncoder().encode(states) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }

    func upsert(_ state: HealthLockState) {
        var states = all()
        if let index = states.firstIndex(where: { $0.deviceID == state.deviceID }) {
            states[index] = state
        } else {
            states.append(state)
        }
        save(states)
    }

    /// Drop every lock, for a restore that replaces the device list.
    func removeAll() {
        save([])
    }

    func remove(deviceID: String) {
        save(all().filter { $0.deviceID != deviceID })
    }
}
