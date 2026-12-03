import Foundation

/// Money formatting that stays readable at both ends of the scale.
enum MoneyFormat {
    /// Standard currency text, e.g. `NT$120` or `$6.00`.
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
