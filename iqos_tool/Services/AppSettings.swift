import Foundation

/// User settings that are not about one particular device.
struct AppSettings: Codable, Equatable, Sendable {
    /// Price of one pack, in the user's own currency. Zero means "not set".
    var packPrice: Double = 0
    /// Whether the one-time "price the history too?" question was answered.
    var hasOfferedBackfill: Bool = false

    /// Keep the device locked for a while after a new stick is detected.
    var healthLockEnabled: Bool = false
    var healthLockMinutes: Int = 15
    /// Upper bound on a lock, so a forgotten setting cannot brick the device for a
    /// day. Also the point where the app starts nagging.
    var healthLockMaximumMinutes: Int = 120

    /// Whether the app should try to read known devices while in the background.
    var backgroundRefreshEnabled: Bool = true
    /// Interval the foreground refresh loop waits between passes, in seconds.
    var autoRefreshInterval: Int = 300

    /// Which devices the statistics screen shows. Empty means all of them.
    var statisticsDeviceIDs: [String] = []

    /// Collect the in-app log and let diagnostics be exported. Off unless asked for:
    /// the buffer is only worth its memory while someone is reading it.
    var debugLoggingEnabled: Bool = false

    /// The old single selection, kept so files written before the multi-select
    /// picker still decode.
    private enum CodingKeys: String, CodingKey {
        case packPrice, hasOfferedBackfill
        case healthLockEnabled, healthLockMinutes, healthLockMaximumMinutes
        case backgroundRefreshEnabled, autoRefreshInterval
        case statisticsDeviceIDs, statisticsDeviceID
        case debugLoggingEnabled
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(packPrice, forKey: .packPrice)
        try container.encode(hasOfferedBackfill, forKey: .hasOfferedBackfill)
        try container.encode(healthLockEnabled, forKey: .healthLockEnabled)
        try container.encode(healthLockMinutes, forKey: .healthLockMinutes)
        try container.encode(healthLockMaximumMinutes, forKey: .healthLockMaximumMinutes)
        try container.encode(backgroundRefreshEnabled, forKey: .backgroundRefreshEnabled)
        try container.encode(autoRefreshInterval, forKey: .autoRefreshInterval)
        try container.encode(statisticsDeviceIDs, forKey: .statisticsDeviceIDs)
        try container.encode(debugLoggingEnabled, forKey: .debugLoggingEnabled)
    }

    var perStickPrice: Double {
        packPrice / Double(PackPricingConstants.sticksPerPack)
    }

    var isPriced: Bool { packPrice > 0 }

    /// Decoded field by field, so a setting added in a later version does not throw
    /// away everything the user already chose.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppSettings()
        packPrice = try container.decodeIfPresent(Double.self, forKey: .packPrice)
            ?? defaults.packPrice
        hasOfferedBackfill = try container.decodeIfPresent(Bool.self, forKey: .hasOfferedBackfill)
            ?? defaults.hasOfferedBackfill
        healthLockEnabled = try container.decodeIfPresent(Bool.self, forKey: .healthLockEnabled)
            ?? defaults.healthLockEnabled
        healthLockMinutes = try container.decodeIfPresent(Int.self, forKey: .healthLockMinutes)
            ?? defaults.healthLockMinutes
        healthLockMaximumMinutes = try container.decodeIfPresent(Int.self, forKey: .healthLockMaximumMinutes)
            ?? defaults.healthLockMaximumMinutes
        backgroundRefreshEnabled = try container.decodeIfPresent(Bool.self, forKey: .backgroundRefreshEnabled)
            ?? defaults.backgroundRefreshEnabled
        autoRefreshInterval = try container.decodeIfPresent(Int.self, forKey: .autoRefreshInterval)
            ?? defaults.autoRefreshInterval
        statisticsDeviceIDs = try container.decodeIfPresent([String].self, forKey: .statisticsDeviceIDs) ?? []
        if statisticsDeviceIDs.isEmpty,
           let legacy = try container.decodeIfPresent(String.self, forKey: .statisticsDeviceID) {
            statisticsDeviceIDs = [legacy]
        }
        debugLoggingEnabled = try container.decodeIfPresent(Bool.self, forKey: .debugLoggingEnabled)
            ?? defaults.debugLoggingEnabled
    }

    init() {}
}

enum PackPricingConstants {
    static let sticksPerPack = 20
}

/// Persists `AppSettings` where both the app and the extension can see them.
final class SettingsStore {
    static let appGroupIdentifier = "group.iqos-tool.iqos-tool"
    private static let key = "app.settings.v2"
    private let defaults: UserDefaults

    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
            ?? UserDefaults(suiteName: SettingsStore.appGroupIdentifier)
            ?? .standard
    }

    func load() -> AppSettings {
        guard let data = defaults.data(forKey: Self.key),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return settings
    }

    func save(_ settings: AppSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.key)
    }
}
