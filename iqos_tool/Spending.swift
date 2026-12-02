import Foundation

/// The pack price the user configured, and the per-stick price it implies.
///
/// A pack holds 20 sticks, so the per-stick price is simply `packPrice / 20`.
/// The value is stored in the device currency; every amount in the UI is
/// formatted with `Locale.current`, so switching region re-renders rather than
/// re-converts.
struct PackPricing: Codable, Equatable {
    static let sticksPerPack = 20

    /// Price of one pack, in the user's currency. Zero means "not configured".
    var packPrice: Double = 0
    /// Whether the one-time "bill the history too?" question has been answered.
    var hasOfferedBackfill = false

    var perStickPrice: Double {
        packPrice / Double(Self.sticksPerPack)
    }

    var isConfigured: Bool {
        packPrice > 0
    }
}

enum PackPricingStore {
    private static let key = "pricing.pack.v1"

    static func load() -> PackPricing {
        guard let data = UserDefaults.standard.data(forKey: key),
              let value = try? JSONDecoder().decode(PackPricing.self, from: data) else {
            return PackPricing()
        }
        return value
    }

    static func save(_ value: PackPricing) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

/// Money formatting that stays stable no matter how small the amount gets.
enum MoneyFormat {
    /// Standard currency text, e.g. `NT$120` or `$6.00`.
    static func string(_ amount: Double) -> String {
        formatter.string(from: NSNumber(value: amount)) ?? fallback(amount)
    }

    /// Same as `string`, but drops the decimals for values that do not have any,
    /// which keeps the dense history tiles readable.
    static func compact(_ amount: Double) -> String {
        let rounded = (amount * 100).rounded() / 100
        if rounded == rounded.rounded() {
            return wholeFormatter.string(from: NSNumber(value: rounded)) ?? fallback(rounded)
        }
        return string(rounded)
    }

    /// Upper bound used by charts so an empty month does not produce a flat axis.
    static func axisMaximum(_ amounts: [Double]) -> Double {
        max(amounts.max() ?? 0, 1)
    }

    private static func fallback(_ amount: Double) -> String {
        String(format: "%.2f", amount)
    }

    private static let formatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = .current
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 0
        return formatter
    }()

    private static let wholeFormatter: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = .current
        formatter.maximumFractionDigits = 0
        return formatter
    }()
}

/// The one-time question asked when a price is configured after usage exists.
///
/// It exists because the device only reports lifetime totals: the stored daily
/// counts were recorded before any price was known, so only the user can say
/// whether they should be priced retrospectively.
struct PackPriceBackfillOffer: Equatable {
    let packPrice: Double
    let stickCount: Int

    var perStickPrice: Double {
        packPrice / Double(PackPricing.sticksPerPack)
    }
}
