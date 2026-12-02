import XCTest
@testable import iqos_tool

/// The scan runs with duplicate reporting so RSSI stays live, which means the same
/// peripheral arrives every 50-100 ms. These pin how much of that reaches the UI.
final class AdvertisementThrottleTests: XCTestCase {
    private let device = UUID()
    private let otherDevice = UUID()
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testFirstSightingIsPublished() {
        var throttle = AdvertisementThrottle()
        XCTAssertTrue(throttle.shouldPublish(id: device, rssi: -60, at: start))
    }

    func testDuplicatesWithinTheSettleIntervalAreDropped() {
        var throttle = AdvertisementThrottle(settleInterval: 1)

        XCTAssertTrue(throttle.shouldPublish(id: device, rssi: -60, at: start))
        for step in 1...4 {
            XCTAssertFalse(
                throttle.shouldPublish(
                    id: device,
                    rssi: -60 - step,
                    at: start.addingTimeInterval(Double(step) * 0.05)
                )
            )
        }
    }

    func testSettledRSSIChangeIsPublishedOnce() {
        var throttle = AdvertisementThrottle(settleInterval: 1)
        XCTAssertTrue(throttle.shouldPublish(id: device, rssi: -60, at: start))

        XCTAssertTrue(throttle.shouldPublish(id: device, rssi: -75, at: start.addingTimeInterval(1.2)))
        XCTAssertFalse(throttle.shouldPublish(id: device, rssi: -75, at: start.addingTimeInterval(2.4)))
        XCTAssertFalse(throttle.shouldPublish(id: device, rssi: -75, at: start.addingTimeInterval(3.6)))
        XCTAssertTrue(throttle.shouldPublish(id: device, rssi: -70, at: start.addingTimeInterval(4.8)))
    }

    func testDevicesAreThrottledIndependently() {
        var throttle = AdvertisementThrottle(settleInterval: 1)
        XCTAssertTrue(throttle.shouldPublish(id: device, rssi: -60, at: start))
        XCTAssertTrue(throttle.shouldPublish(id: otherDevice, rssi: -80, at: start.addingTimeInterval(0.1)))
    }

    func testResetStartsAFreshScan() {
        var throttle = AdvertisementThrottle(settleInterval: 1)
        XCTAssertTrue(throttle.shouldPublish(id: device, rssi: -60, at: start))
        XCTAssertFalse(throttle.shouldPublish(id: device, rssi: -70, at: start.addingTimeInterval(0.1)))

        throttle.reset()
        XCTAssertTrue(throttle.shouldPublish(id: device, rssi: -70, at: start.addingTimeInterval(0.2)))
    }

    /// Five seconds of advertisements every 50 ms must not become five seconds of
    /// UI updates and log lines.
    func testFloodIsReducedToAFewEvents() {
        var throttle = AdvertisementThrottle(settleInterval: 1)
        var published = 0
        for step in 0..<100 {
            let when = start.addingTimeInterval(Double(step) * 0.05)
            if throttle.shouldPublish(id: device, rssi: -60 - (step % 20), at: when) {
                published += 1
            }
        }
        XCTAssertGreaterThan(published, 0)
        XCTAssertLessThan(published, 10)
    }
}
