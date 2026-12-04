import XCTest
@testable import iqos_tool

/// Settings and device naming both outlive the version that wrote them, so the two
/// ways that breaks — a new field, a re-pair — are pinned here.
final class SettingsAndNamingTests: XCTestCase {
    func testDecodingSettingsWithoutTheDebugFlagKeepsWhatWasChosen() throws {
        // Written by the previous version: every key except the one added since.
        let legacy = """
        {"packPrice":120,"hasOfferedBackfill":true,"healthLockEnabled":true,
         "healthLockMinutes":30,"healthLockMaximumMinutes":90,
         "backgroundRefreshEnabled":false,"autoRefreshInterval":600}
        """
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(legacy.utf8))

        XCTAssertEqual(settings.packPrice, 120)
        XCTAssertTrue(settings.hasOfferedBackfill)
        XCTAssertTrue(settings.healthLockEnabled)
        XCTAssertEqual(settings.healthLockMinutes, 30)
        XCTAssertEqual(settings.healthLockMaximumMinutes, 90)
        XCTAssertFalse(settings.backgroundRefreshEnabled)
        XCTAssertEqual(settings.autoRefreshInterval, 600)
        XCTAssertFalse(settings.debugLoggingEnabled)
    }

    func testUpsertKeepsTheNameTheUserChose() {
        let defaults = UserDefaults(suiteName: "naming.\(UUID().uuidString)")!
        let store = KnownDeviceStore(defaults: defaults)
        store.upsert(
            KnownDevice(id: "A", name: "IQOS ILUMA i ONE", customName: "Desk", model: .ilumaIOne)
        )

        // A re-pair carries the advertised name again and must not rename it.
        store.upsert(KnownDevice(id: "A", name: "IQOS ILUMA i ONE", model: .ilumaIOne))

        let stored = store.all().first
        XCTAssertEqual(stored?.customName, "Desk")
        XCTAssertEqual(stored?.displayName, "Desk")
        XCTAssertEqual(stored?.name, "IQOS ILUMA i ONE", "the advertised name stays usable for scanning")
    }

    func testRenameReachesTheLedgerAndSurvivesALaterRead() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var ledger = UsageLedger.empty
        let first = LifetimeCounters(sticks: 100, puffs: 1_000, heatingSeconds: 10_000)
        let second = LifetimeCounters(sticks: 101, puffs: 1_013, heatingSeconds: 10_180)
        let now = Date()

        ledger.record(counters: first, id: "A", name: "IQOS ILUMA i ONE", model: .ilumaIOne,
                      pricePerStick: nil, date: now, calendar: calendar)
        ledger.rename(id: "A", to: "Kitchen")

        XCTAssertEqual(ledger.device(id: "A")?.name, "Kitchen")

        ledger.record(counters: second, id: "A", name: "Kitchen", model: .ilumaIOne,
                      pricePerStick: nil, date: now, calendar: calendar)

        XCTAssertEqual(ledger.device(id: "A")?.name, "Kitchen")
        XCTAssertEqual(ledger.device(id: "A")?.totals.sticks, 1)
    }

    func testLogSurvivesARelaunchAndStaysBounded() {
        let defaults = UserDefaults(suiteName: "log.\(UUID().uuidString)")!
        let store = LogStore(defaults: defaults)
        store.append(IQOSLogEntry(kind: .warning, deviceID: "A", message: "first"))
        store.append(IQOSLogEntry(kind: .success, deviceID: "A", message: "second"))

        let reopened = LogStore(defaults: defaults).load()
        XCTAssertEqual(reopened.count, 2)
        XCTAssertEqual(reopened.first?.message, "second", "newest first")

        for index in 0..<(LogStore.capacity + 5) {
            store.append(IQOSLogEntry(kind: .info, deviceID: nil, message: "entry \(index)"))
        }
        let capped = LogStore(defaults: defaults).load()
        XCTAssertEqual(capped.count, LogStore.capacity)
        XCTAssertEqual(capped.first?.message, "entry \(LogStore.capacity + 4)")

        XCTAssertFalse(IQOSLogEntry.Kind.info.isAlwaysKept, "narration needs debug logging")
        XCTAssertTrue(IQOSLogEntry.Kind.failure.isAlwaysKept, "problems are always kept")
    }

    func testLifetimeQuerySeparatesDeviceTotalsFromRecordedUsage() {
        let now = Date()
        var ledger = UsageLedger.empty
        ledger.record(counters: LifetimeCounters(sticks: 900, puffs: 12_000, heatingSeconds: 200_000),
                      id: "A", name: "A", model: .ilumaIOne, pricePerStick: nil, date: now)
        ledger.record(counters: LifetimeCounters(sticks: 903, puffs: 12_040, heatingSeconds: 200_400),
                      id: "A", name: "A", model: .ilumaIOne, pricePerStick: nil, date: now)

        let rows = UsageQuery.lifetime(in: ledger, deviceID: nil)

        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.counters?.sticks, 903)
        XCTAssertEqual(rows.first?.recorded.sticks, 3, "only the growth is attributable to a period")
        XCTAssertEqual(rows.first?.counters?.heatingSeconds, 200_400)
    }
}
