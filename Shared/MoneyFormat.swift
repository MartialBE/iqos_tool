import Foundation

/// Money formatting that stays readable at both ends of the scale.
///
/// One currency symbol for every language: the amount is the point, and letting the
/// system pick the locale's symbol turned "花费" into `HK$84.8`, which pushed the tile
/// wider than its three neighbours. The grouping and decimal separators are fixed too,
/// so the same number reads the same way everywhere.
enum MoneyFormat {
    /// Currency text with up to two decimals, e.g. `$6.5` or `$195.2`.
    static func string(_ amount: Double) -> String {
        formatter.string(from: NSNumber(value: amount)) ?? fallback(amount)
    }

    /// Same as `string`, but drops the decimals when there are none, which keeps
    /// dense history tiles and chart axes readable.
    static func compact(_ amount: Double) -> String {
        let rounded = (amount * 100).rounded() / 100
        if rounded == rounded.rounded() {
            return wholeFormatter.string(from: NSNumber(value: rounded)) ?? fallback(rounded)
        }
        return string(rounded)
    }

    /// Upper bound for a chart axis so an empty month does not collapse to zero.
    static func axisMaximum(_ amounts: [Double]) -> Double {
        max(amounts.max() ?? 0, 1)
    }

    private static func fallback(_ amount: Double) -> String {
        String(format: "$%.2f", amount)
    }

    private static func makeFormatter(maximumFractionDigits: Int, minimumFractionDigits: Int = 0) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        // Both, and the locale last: `currencySymbol` alone is dropped when the locale
        // is changed afterwards, and `currencyCode` alone lets the locale pick.
        formatter.currencyCode = "USD"
        formatter.locale = Locale(identifier: "en_US")
        formatter.currencySymbol = "$"
        formatter.maximumFractionDigits = maximumFractionDigits
        formatter.minimumFractionDigits = minimumFractionDigits
        return formatter
    }

    private static let formatter = makeFormatter(maximumFractionDigits: 2)

    private static let wholeFormatter = makeFormatter(maximumFractionDigits: 0)
}
