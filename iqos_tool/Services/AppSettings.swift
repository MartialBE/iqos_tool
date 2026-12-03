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

    /// `nil` means "all devices merged".
    var statisticsDeviceID: String?

    var perStickPrice: Double {
        packPrice / Double(PackPricingConstants.sticksPerPack)
    }

    var isPriced: Bool { packPrice > 0 }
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
