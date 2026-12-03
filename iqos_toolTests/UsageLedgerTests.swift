import XCTest
@testable import iqos_tool

/// The ledger is the only place where "what the device reported" becomes "what the
/// user did", so the differencing rules are pinned here rather than in the UI.
final class UsageLedgerTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 12, month: Int = 12, year: Int = 2026) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        return calendar.date(from: components)!
    }

    private func counters(_ sticks: Int, _ puffs: Int, _ seconds: Int) -> LifetimeCounters {
        LifetimeCounters(sticks: sticks, puffs: puffs, heatingSeconds: seconds)
    }

    func testFirstReadOnlyEstablishesBaseline() {
        var ledger = UsageLedger.empty
        let outcome = ledger.record(
            counters: counters(6000, 80_000, 900_000),
            id: "A", name: "A", model: .ilumaIOne, pricePerStick: 5,
            date: date(1, 10), calendar: calendar
        )

        XCTAssertTrue(outcome.isBaseline)
        XCTAssertEqual(outcome.delta.sticks, 0)
        XCTAssertEqual(ledger.device(id: "A")?.totals.sticks, 0)
    }

    func testGrowthIsAttributedToTheReadingHour() {
        var ledger = UsageLedger.empty
        _ = ledger.record(
            counters: counters(6000, 80_000, 900_000),
            id: "A", name: "A", model: .ilumaIOne, pricePerStick: 5,
            date: date(1, 10), calendar: calendar
        )
        let outcome = ledger.record(
            counters: counters(6003, 80_040, 900_300),
            id: "A", name: "A", model: .ilumaIOne, pricePerStick: 5,
            date: date(1, 14), calendar: calendar
        )

        XCTAssertEqual(outcome.delta.sticks, 3)
        XCTAssertEqual(outcome.delta.puffs, 40)
        XCTAssertEqual(outcome.delta.heatingSeconds, 300)
        XCTAssertEqual(outcome.delta.spend, 15)
        XCTAssertTrue(outcome.delta.isPriced)

        let hours = UsageQuery.hours(on: date(1), deviceID: nil, ledger: ledger, calendar: calendar)
        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours[14].totals.sticks, 3)
        XCTAssertEqual(hours[10].totals.sticks, 0)
    }

    func testMissingPriceLeavesUsageUnpriced() {
        var ledger = UsageLedger.empty
        _ = ledger.record(counters: counters(10, 100, 1000), id: "B", name: "B",
                          model: .ilumaIOne, pricePerStick: nil, date: date(1, 9), calendar: calendar)
        _ = ledger.record(counters: counters(12, 130, 1300), id: "B", name: "B",
                          model: .ilumaIOne, pricePerStick: nil, date: date(1, 11), calendar: calendar)

        let totals = UsageQuery.totals(
            in: calendar.dateInterval(of: .day, for: date(1))!,
            deviceID: nil, ledger: ledger, calendar: calendar
        )
        XCTAssertEqual(totals.sticks, 2)
        XCTAssertEqual(totals.spend, 0)
        XCTAssertFalse(totals.isPriced)
    }

    /// A factory reset makes the counters smaller. Billing the difference would
    /// invent a negative amount, so the ledger rebaselines instead.
    func testCounterResetRebaselinesInsteadOfBilling() {
        var ledger = UsageLedger.empty
        _ = ledger.record(counters: counters(5000, 70_000, 800_000), id: "C", name: "C",
                          model: .ilumaIOne, pricePerStick: 4, date: date(2, 9), calendar: calendar)
        _ = ledger.record(counters: counters(5002, 70_020, 800_100), id: "C", name: "C",
                          model: .ilumaIOne, pricePerStick: 4, date: date(2, 10), calendar: calendar)

        let reset = ledger.record(counters: counters(3, 20, 100), id: "C", name: "C",
                                  model: .ilumaIOne, pricePerStick: 4, date: date(2, 11), calendar: calendar)
        XCTAssertTrue(reset.counterWentBackwards)
        XCTAssertEqual(reset.delta.sticks, 0)

        let resumed = ledger.record(counters: counters(5, 30, 200), id: "C", name: "C",
                                    model: .ilumaIOne, pricePerStick: 4, date: date(2, 12), calendar: calendar)
        XCTAssertEqual(resumed.delta.sticks, 2)

        let totals = UsageQuery.totals(
            in: calendar.dateInterval(of: .day, for: date(2))!,
            deviceID: nil, ledger: ledger, calendar: calendar
        )
        XCTAssertEqual(totals.sticks, 4)
    }

    func testDevicesMergeAndCanBeFiltered() {
        var ledger = UsageLedger.empty
        for (id, base) in [("phone", 1000), ("spare", 200)] {
            _ = ledger.record(counters: counters(base, base * 10, base * 100), id: id, name: id,
                              model: .ilumaIOne, pricePerStick: 2, date: date(3, 8), calendar: calendar)
            _ = ledger.record(counters: counters(base + 4, base * 10 + 40, base * 100 + 400), id: id, name: id,
                              model: .ilumaIOne, pricePerStick: 2, date: date(3, 9), calendar: calendar)
        }
        let interval = calendar.dateInterval(of: .day, for: date(3))!

        XCTAssertEqual(UsageQuery.totals(in: interval, deviceID: nil, ledger: ledger, calendar: calendar).sticks, 8)
        XCTAssertEqual(UsageQuery.totals(in: interval, deviceID: "phone", ledger: ledger, calendar: calendar).sticks, 4)

        let byDevice = UsageQuery.totalsByDevice(in: interval, ledger: ledger, calendar: calendar)
        XCTAssertEqual(byDevice.count, 2)
        XCTAssertEqual(byDevice.first?.device.id, "phone")
    }

    func testDimensionSeriesPreserveTotals() {
        var ledger = UsageLedger.empty
        _ = ledger.record(counters: counters(10, 100, 1000), id: "D", name: "D",
                          model: .ilumaIOne, pricePerStick: 1, date: date(4, 9), calendar: calendar)
        _ = ledger.record(counters: counters(14, 160, 1500), id: "D", name: "D",
                          model: .ilumaIOne, pricePerStick: 1, date: date(4, 20), calendar: calendar)
        let span = DateInterval(start: date(1, 0), end: date(31, 0))

        for dimension in UsageDimension.allCases where dimension != .hour {
            let series = UsageQuery.buckets(dimension, in: span, deviceID: nil, ledger: ledger, calendar: calendar)
            XCTAssertEqual(series.map { $0.totals.sticks }.reduce(0, +), 4, "\(dimension.rawValue) lost sticks")
        }
    }

    func testInsightsDeriveStreakAndAverages() {
        var ledger = UsageLedger.empty
        var sticks = 100
        for offset in (0..<3).reversed() {
            let day = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: date(5)))!
            _ = ledger.record(counters: counters(sticks, sticks * 13, sticks * 280), id: "E", name: "E",
                              model: .ilumaIOne, pricePerStick: 3,
                              date: calendar.date(byAdding: .hour, value: 20, to: day)!, calendar: calendar)
            sticks += offset == 0 ? 2 : 3
            _ = ledger.record(counters: counters(sticks, sticks * 13, sticks * 280), id: "E", name: "E",
                              model: .ilumaIOne, pricePerStick: 3,
                              date: calendar.date(byAdding: .hour, value: 21, to: day)!, calendar: calendar)
        }
        let span = DateInterval(
            start: calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: date(5)))!,
            end: calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: date(5)))!
        )
        let insights = UsageQuery.insights(in: span, deviceID: nil, ledger: ledger, calendar: calendar, now: date(5, 22))

        XCTAssertEqual(insights.streakDays, 3)
        XCTAssertEqual(insights.trackedDays, 3)
        XCTAssertNotNil(insights.puffsPerStick)
        XCTAssertEqual(insights.busiestHour, 21)
    }

    func testMigrationKeepsLegacyDaysAndIsIdempotent() {
        var ledger = UsageLedger.empty
        let days: [UsageMigration.LegacyDay] = [
            .init(dayIdentifier: "2026-12-1", count: 12, spent: 60),
            .init(dayIdentifier: "2026-12-2", count: 7, spent: nil)
        ]
        XCTAssertTrue(UsageMigration.migrate(days, into: &ledger))

        let span = DateInterval(start: date(1, 0), end: date(30, 0))
        let totals = UsageQuery.totalsByDevice(in: span, ledger: ledger, calendar: calendar).first?.totals
        XCTAssertEqual(totals?.sticks, 19)
        XCTAssertEqual(totals?.spend, 60)

        // A migrated device has no counter baseline, so a later read must not be
        // billed against a history it predates.
        XCTAssertNil(ledger.device(id: UsageMigration.legacyDeviceID)?.lastCounters)

        UsageMigration.migrate([days[0]], into: &ledger)
        let again = UsageQuery.totalsByDevice(in: span, ledger: ledger, calendar: calendar).first?.totals
        XCTAssertEqual(again?.sticks, 19)
    }

    func testLedgerSurvivesEncoding() throws {
        var ledger = UsageLedger.empty
        _ = ledger.record(counters: counters(10, 100, 1000), id: "F", name: "F",
                          model: .ilumaIOne, pricePerStick: 2, date: date(6, 9), calendar: calendar)
        _ = ledger.record(counters: counters(12, 140, 1200), id: "F", name: "F",
                          model: .ilumaIOne, pricePerStick: 2, date: date(6, 15), calendar: calendar)

        let data = try JSONEncoder().encode(ledger)
        let decoded = try JSONDecoder().decode(UsageLedger.self, from: data)

        let interval = calendar.dateInterval(of: .day, for: date(6))!
        XCTAssertEqual(
            UsageQuery.totals(in: interval, deviceID: nil, ledger: decoded, calendar: calendar).puffs,
            UsageQuery.totals(in: interval, deviceID: nil, ledger: ledger, calendar: calendar).puffs
        )
    }
}
