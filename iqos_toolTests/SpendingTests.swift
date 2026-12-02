import XCTest
@testable import iqos_tool

/// Money is the part of this feature the user cannot check by eye, so the billing
/// rules are pinned here: pack price / 20, only the growth between reads is
/// charged, and the one-time backfill decision is what decides whether past days
/// carry a price.
final class SpendingTests: XCTestCase {
    private var store: UserDefaults!
    private let suiteName = "SpendingTests"

    override func setUp() {
        super.setUp()
        UserDefaults().removePersistentDomain(forName: suiteName)
        store = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        store.removePersistentDomain(forName: suiteName)
        store = nil
        super.tearDown()
    }

    // MARK: - Pricing

    func testPerStickPriceIsOneTwentiethOfThePack() {
        XCTAssertEqual(PackPricing.sticksPerPack, 20)
        XCTAssertEqual(PackPricing(packPrice: 120).perStickPrice, 6, accuracy: 0.0001)
        XCTAssertEqual(PackPricing(packPrice: 95).perStickPrice, 4.75, accuracy: 0.0001)
        XCTAssertFalse(PackPricing(packPrice: 0).isConfigured)
        XCTAssertTrue(PackPricing(packPrice: 1).isConfigured)
    }

    func testPricingRoundTripsThroughTheStore() {
        var pricing = PackPricing(packPrice: 130)
        pricing.hasOfferedBackfill = true
        PackPricingStore.save(pricing)

        let loaded = PackPricingStore.load()
        XCTAssertEqual(loaded.packPrice, 130, accuracy: 0.0001)
        XCTAssertTrue(loaded.hasOfferedBackfill)
    }

    // MARK: - Billing

    /// The first read of a device only establishes the baseline: the lifetime
    /// counter is not "usage since install", so it must not be billed.
    func testFirstReadOnlyEstablishesBaseline() {
        let snapshot = LocalUsageHistoryStore.update(
            totalSticks: 1000,
            pricePerStick: 5,
            store: store
        )
        XCTAssertEqual(snapshot.todayCount, 0)
        XCTAssertEqual(snapshot.todaySpend, 0)
    }

    func testChargesOnlyTheGrowthBetweenReads() {
        _ = LocalUsageHistoryStore.update(totalSticks: 1000, pricePerStick: 5, store: store)
        let afterThree = LocalUsageHistoryStore.update(totalSticks: 1003, pricePerStick: 5, store: store)

        XCTAssertEqual(afterThree.todayCount, 3)
        XCTAssertEqual(afterThree.todaySpend, 15, accuracy: 0.0001)

        let afterFive = LocalUsageHistoryStore.update(totalSticks: 1005, pricePerStick: 5, store: store)
        XCTAssertEqual(afterFive.todayCount, 5)
        XCTAssertEqual(afterFive.todaySpend, 25, accuracy: 0.0001)
    }

    /// "Every new stick uses the latest price": sticks counted after a price
    /// change use the new price while the earlier ones keep what they cost.
    func testPriceChangeAppliesOnlyToSticksCountedAfterwards() {
        _ = LocalUsageHistoryStore.update(totalSticks: 1000, pricePerStick: 5, store: store)
        _ = LocalUsageHistoryStore.update(totalSticks: 1002, pricePerStick: 5, store: store)
        let afterPriceChange = LocalUsageHistoryStore.update(totalSticks: 1004, pricePerStick: 8, store: store)

        XCTAssertEqual(afterPriceChange.todayCount, 4)
        XCTAssertEqual(afterPriceChange.todaySpend, 2 * 5 + 2 * 8, accuracy: 0.0001)
    }

    func testNoPriceRecordsSticksWithoutCharge() {
        _ = LocalUsageHistoryStore.update(totalSticks: 1000, pricePerStick: nil, store: store)
        let snapshot = LocalUsageHistoryStore.update(totalSticks: 1004, pricePerStick: nil, store: store)

        XCTAssertEqual(snapshot.todayCount, 4)
        XCTAssertEqual(snapshot.todaySpend, 0)
        XCTAssertEqual(snapshot.totalSpend, 0)
    }

    // MARK: - Backfill

    func testRepriceHistoryBillsEveryRecordedDay() {
        let today = Date()
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!

        _ = LocalUsageHistoryStore.update(totalSticks: 1000, pricePerStick: nil, date: yesterday, store: store)
        _ = LocalUsageHistoryStore.update(totalSticks: 1010, pricePerStick: nil, date: yesterday, store: store)
        _ = LocalUsageHistoryStore.update(totalSticks: 1010, pricePerStick: nil, date: today, store: store)
        _ = LocalUsageHistoryStore.update(totalSticks: 1003, pricePerStick: nil, date: today, store: store)

        let repriced = LocalUsageHistoryStore.repriceHistory(perStick: 6, date: today, store: store)

        XCTAssertEqual(repriced.totalSticksRecorded, 10)
        XCTAssertEqual(repriced.totalSpend, 60, accuracy: 0.0001)
        XCTAssertEqual(repriced.todaySpend, 0, accuracy: 0.0001)
    }

    /// Declining the offer must leave the past untouched while still charging
    /// whatever happens next.
    func testDecliningBackfillKeepsHistoryUnbilled() {
        _ = LocalUsageHistoryStore.update(totalSticks: 1000, pricePerStick: nil, store: store)
        let beforePrice = LocalUsageHistoryStore.update(totalSticks: 1004, pricePerStick: nil, store: store)
        XCTAssertEqual(beforePrice.totalSpend, 0)

        let afterPrice = LocalUsageHistoryStore.update(totalSticks: 1007, pricePerStick: 7, store: store)

        XCTAssertEqual(afterPrice.totalSticksRecorded, 7)
        XCTAssertEqual(afterPrice.todaySpend, 21, accuracy: 0.0001)
        XCTAssertEqual(afterPrice.totalSpend, 21, accuracy: 0.0001)
    }

    // MARK: - Aggregates

    func testMonthAndTotalAggregateAcrossDays() {
        let calendar = Calendar.current
        let today = Date()
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!

        _ = LocalUsageHistoryStore.update(totalSticks: 500, pricePerStick: 4, date: yesterday, store: store)
        _ = LocalUsageHistoryStore.update(totalSticks: 503, pricePerStick: 4, date: yesterday, store: store)
        _ = LocalUsageHistoryStore.update(totalSticks: 503, pricePerStick: 4, date: today, store: store)
        let snapshot = LocalUsageHistoryStore.update(totalSticks: 505, pricePerStick: 4, date: today, store: store)

        XCTAssertEqual(snapshot.todaySpend, 8, accuracy: 0.0001)
        XCTAssertEqual(snapshot.monthSpend, 20, accuracy: 0.0001)
        XCTAssertEqual(snapshot.totalSpend, 20, accuracy: 0.0001)
    }

    func testStreakCountsConsecutiveActiveDaysEndingToday() {
        let calendar = Calendar.current
        let today = Date()
        var total: UInt32 = 100

        for offset in (0...3).reversed() {
            let day = calendar.date(byAdding: .day, value: -offset, to: today)!
            _ = LocalUsageHistoryStore.update(totalSticks: total, pricePerStick: 1, date: day, store: store)
            total += 2
            _ = LocalUsageHistoryStore.update(totalSticks: total, pricePerStick: 1, date: day, store: store)
        }

        let snapshot = LocalUsageHistoryStore.loadSnapshot(store: store)
        XCTAssertEqual(snapshot.currentStreak, 4)
    }

    // MARK: - Formatting

    func testCompactDropsDecimalsOnlyWhenThereAreNone() {
        let whole = MoneyFormat.compact(120)
        XCTAssertFalse(whole.contains("."))

        let fractional = MoneyFormat.compact(4.75)
        XCTAssertTrue(fractional.contains("75") || fractional.contains("8"))
    }
}
