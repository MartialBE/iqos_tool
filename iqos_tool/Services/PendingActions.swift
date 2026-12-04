import Foundation

/// A setting change the app has decided on but could not necessarily deliver.
///
/// The device refuses Bluetooth connections while a stick is in it, and the app can
/// be suspended for hours, so "apply this" sometimes has to become "apply this the
/// next time we can reach the device".
enum DeviceAction: Codable, Equatable, Sendable {
    case brightness(UInt8)
    case autoStart(Bool)
    case flexPuff(Bool)
    case lock
    case unlock

    /// Two queued actions with the same key describe the same setting, and only the
    /// newest one matters: queueing "brightness 100" then "brightness 30" must not
    /// replay both in order later.
    var dedupeKey: String {
        switch self {
        case .brightness: return "brightness"
        case .autoStart: return "autoStart"
        case .flexPuff: return "flexPuff"
        case .lock, .unlock: return "lock"
        }
    }
}

struct QueuedAction: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var deviceID: String
    var action: DeviceAction
    var createdAt: Date
    var attempts: Int
    var lastFailure: String?

    init(deviceID: String, action: DeviceAction, createdAt: Date = Date()) {
        self.id = UUID()
        self.deviceID = deviceID
        self.action = action
        self.createdAt = createdAt
        self.attempts = 0
        self.lastFailure = nil
    }
}

/// The deferred queue, persisted so it survives the app being killed.
final class PendingActionStore {
    static let appGroupIdentifier = "group.iqos-tool.iqos-tool"
    private static let key = "actions.pending.v1"
    /// Give up on an action after this long; by then the user has forgotten it.
    static let expiry: TimeInterval = 3 * 24 * 3600
    static let maximumAttempts = 20

    private let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
            ?? UserDefaults(suiteName: PendingActionStore.appGroupIdentifier)
            ?? .standard
    }

    func all(now: Date = Date()) -> [QueuedAction] {
        guard let data = defaults.data(forKey: Self.key),
              let actions = try? JSONDecoder().decode([QueuedAction].self, from: data) else {
            return []
        }
        let live = actions.filter {
            now.timeIntervalSince($0.createdAt) < Self.expiry && $0.attempts < Self.maximumAttempts
        }
        if live.count != actions.count { save(live) }
        return live
    }

    @discardableResult
    func save(_ actions: [QueuedAction]) -> Bool {
        guard let data = try? JSONEncoder().encode(actions) else { return false }
        defaults.set(data, forKey: Self.key)
        return true
    }

    /// Queue an action, replacing any older action that targets the same setting.
    @discardableResult
    func enqueue(_ action: DeviceAction, for deviceID: String, now: Date = Date()) -> [QueuedAction] {
        var actions = all(now: now)
        actions.removeAll { $0.deviceID == deviceID && $0.action.dedupeKey == action.dedupeKey }
        actions.append(QueuedAction(deviceID: deviceID, action: action, createdAt: now))
        save(actions)
        return actions
    }

    func remove(ids: Set<UUID>, now: Date = Date()) -> [QueuedAction] {
        let actions = all(now: now).filter { !ids.contains($0.id) }
        save(actions)
        return actions
    }

    func recordFailure(id: UUID, message: String, now: Date = Date()) -> [QueuedAction] {
        var actions = all(now: now)
        if let index = actions.firstIndex(where: { $0.id == id }) {
            actions[index].attempts += 1
            actions[index].lastFailure = message
        }
        save(actions)
        return actions
    }

    /// Swap the whole queue, for a restore.
    func replaceAll(with actions: [QueuedAction]) -> [QueuedAction] {
        save(actions)
        return actions
    }

    func removeAll(for deviceID: String, now: Date = Date()) -> [QueuedAction] {
        let actions = all(now: now).filter { $0.deviceID != deviceID }
        save(actions)
        return actions
    }
}

extension DeviceAction {
    /// Human readable form for the settings screen and the log.
    var localizedSummary: String {
        switch self {
        case let .brightness(percent): return "Brightness → \(percent)%"
        case let .autoStart(enabled): return "Auto Start → \(enabled ? "on" : "off")"
        case let .flexPuff(enabled): return "FlexPuff → \(enabled ? "on" : "off")"
        case .lock: return "Lock device"
        case .unlock: return "Unlock device"
        }
    }
}
