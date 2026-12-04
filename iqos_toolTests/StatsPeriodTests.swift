import XCTest
@testable import iqos_tool

/// The period decides the bucketing, the stepping and whether a comparison exists.
/// Getting any of those wrong turns into a chart that lies about its own axis.
final class StatsPeriodTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.firstWeekday = 1
        return calendar
    }()

    private func date(_ day: Int, month: Int = 12, year: Int = 2026) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return calendar.date(from: components)!
    }

    private func make(_ period: StatsPeriod, ledger: UsageLedger = .empty) -> StatsRange? {
        StatsRange.make(period: period, anchor: date(6), customRange: nil, ledger: ledger, calendar: calendar)
    }

    func testEachPeriodBucketsTheWayItsNameSays() {
        XCTAssertEqual(make(.day)?.period.dimension, .hour)
        XCTAssertEqual(make(.week)?.period.dimension, .day)
        XCTAssertEqual(make(.month)?.period.dimension, .day)
        XCTAssertEqual(make(.year)?.period.dimension, .month)
        XCTAssertNil(make(.all)?.period.dimension, "the lifetime view has no axis")
    }

    func testWeekAndMonthAreNaturalPeriods() {
        let week = make(.week)
        XCTAssertEqual(week?.interval.duration, 7 * 86_400)

        let month = make(.month)
        let days = month.flatMap {
            calendar.range(of: .day, in: .month, for: $0.interval.start)?.count
        }
        XCTAssertEqual(days, 31, "December has 31 days")
    }

    func testComparisonIsOfferedOnlyWhereItMeansSomething() {
        XCTAssertNotNil(make(.week)?.previous)
        XCTAssertNotNil(make(.year)?.previous)
        XCTAssertNil(make(.all)?.previous, "nothing to compare a lifetime to")
    }

    func testLifetimeNeedsAtLeastOneRecord() {
        XCTAssertNil(make(.all), "no records means no range")

        var ledger = UsageLedger.empty
        ledger.record(counters: LifetimeCounters(sticks: 5, puffs: 50, heatingSeconds: 300),
                      id: "A", name: "A", model: .ilumaIOne, pricePerStick: nil,
                      date: date(1), calendar: calendar)
        let all = make(.all, ledger: ledger)
        XCTAssertNotNil(all)
        XCTAssertFalse(all?.period.hasChart ?? true)
    }

    func testSteppingMovesOneWholePeriodAndStopsAtToday() {
        let week = make(.week)
        let back = week?.stepped(by: -1, now: date(20), calendar: calendar)
        XCTAssertEqual(back?.interval.end, week?.interval.start)

        let forward = week?.stepped(by: 1, now: date(20), calendar: calendar)
        XCTAssertEqual(forward?.interval, week?.interval, "cannot step into the future")
    }
}
