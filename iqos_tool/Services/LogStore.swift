import Foundation

/// One line of the in-app log.
///
/// Persisted, because the interesting runs are the ones that ended yesterday: a
/// report of "it never connects" is only answerable if the failed attempts survived
/// the app being killed.
struct IQOSLogEntry: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case info, success, warning, failure

        /// Whether this kind is worth keeping when the user has not turned debug
        /// logging on. Problems and outcomes stay; narration does not.
        var isAlwaysKept: Bool {
            switch self {
            case .info: return false
            case .success, .warning, .failure: return true
            }
        }
    }

    var id = UUID()
    var date = Date()
    var kind: Kind
    var deviceID: String?
    var message: String
}

/// The log on disk: newest first, bounded, and readable while the app is still
/// starting up.
final class LogStore {
    static let appGroupIdentifier = "group.iqos-tool.iqos-tool"
    static let capacity = 600
    private static let key = "log.entries.v1"

    private let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
            ?? UserDefaults(suiteName: LogStore.appGroupIdentifier)
            ?? .standard
    }

    func load() -> [IQOSLogEntry] {
        guard let data = defaults.data(forKey: Self.key),
              let entries = try? JSONDecoder().decode([IQOSLogEntry].self, from: data) else {
            return []
        }
        return entries
    }

    /// Append newest-first, dropping the oldest past the capacity.
    @discardableResult
    func append(_ entry: IQOSLogEntry) -> [IQOSLogEntry] {
        var entries = load()
        entries.insert(entry, at: 0)
        if entries.count > Self.capacity {
            entries.removeLast(entries.count - Self.capacity)
        }
        save(entries)
        return entries
    }

    @discardableResult
    func append(contentsOf newEntries: [IQOSLogEntry]) -> [IQOSLogEntry] {
        guard !newEntries.isEmpty else { return load() }
        var entries = newEntries.sorted { $0.date > $1.date } + load()
        if entries.count > Self.capacity {
            entries.removeLast(entries.count - Self.capacity)
        }
        save(entries)
        return entries
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }

    private func save(_ entries: [IQOSLogEntry]) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
