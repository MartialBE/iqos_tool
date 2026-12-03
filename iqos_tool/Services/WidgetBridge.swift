import Foundation
import WidgetKit

/// The small, read-only slice of app state the widgets draw.
///
/// Written on every successful read; the widget never opens the ledger itself so
/// the extension does not need to understand the data model or its migration.
struct WidgetSnapshot: Codable, Equatable, Sendable {
    struct DeviceLine: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var battery: Int?
        var isReachable: Bool
    }

    var generatedAt: Date
    var today: UsageTotals
    var week: UsageTotals
    var month: UsageTotals
    var streakDays: Int
    var isPriced: Bool
    var devices: [DeviceLine]

    static let placeholder = WidgetSnapshot(
        generatedAt: Date(),
        today: .zero,
        week: .zero,
        month: .zero,
        streakDays: 0,
        isPriced: false,
        devices: []
    )
}

enum WidgetBridge {
    static let appGroupIdentifier = "group.iqos-tool.iqos-tool"
    static let snapshotFileName = "widget-snapshot.json"
    static let usageWidgetKind = "iqos_today_usage_widget"
    static let controlWidgetKind = "iqos_control_widget"

    static var fileURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)?
            .appendingPathComponent(snapshotFileName, isDirectory: false)
    }

    static func load() -> WidgetSnapshot {
        guard let fileURL, let data = try? Data(contentsOf: fileURL),
              let snapshot = try? decoder.decode(WidgetSnapshot.self, from: data) else {
            return .placeholder
        }
        return snapshot
    }

    @discardableResult
    static func write(_ snapshot: WidgetSnapshot) -> Bool {
        guard let fileURL else { return false }
        guard let data = try? encoder.encode(snapshot) else { return false }
        do {
            try data.write(to: fileURL, options: [.atomic])
            WidgetCenter.shared.reloadTimelines(ofKind: usageWidgetKind)
            WidgetCenter.shared.reloadTimelines(ofKind: controlWidgetKind)
            return true
        } catch {
            return false
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
