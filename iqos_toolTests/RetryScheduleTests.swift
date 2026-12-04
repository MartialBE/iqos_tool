import XCTest
@testable import iqos_tool

/// The scheduled poll is the only place that backs off: a pending connection in the
/// background is held by iOS for free and must never be spaced out or cancelled. What
/// these pin down is that the foreground poll does not keep paying 20 seconds a minute
/// for a device that is simply asleep on a desk.
final class RetryScheduleTests: XCTestCase {
    func testHealthyScheduleDoesNotDelay() {
        let schedule = RetrySchedule()
        XCTAssertTrue(schedule.isHealthy)
        XCTAssertEqual(RetrySchedule.delay(afterFailures: 0), 0)
    }

    func testDelayDoublesFromOneMinute() {
        XCTAssertEqual(RetrySchedule.delay(afterFailures: 1), 60)
        XCTAssertEqual(RetrySchedule.delay(afterFailures: 2), 120)
        XCTAssertEqual(RetrySchedule.delay(afterFailures: 3), 240)
    }

    func testDelayIsCappedAtFiveMinutes() {
        XCTAssertEqual(RetrySchedule.delay(afterFailures: 4), 300)
        XCTAssertEqual(RetrySchedule.delay(afterFailures: 9), 300)
        XCTAssertEqual(RetrySchedule.delay(afterFailures: 99), 300, "a long absence must not overflow or exceed the cap")
    }

    func testFailureSequenceIsMonotonicAndBounded() {
        var schedule = RetrySchedule()
        var delays: [TimeInterval] = []
        for _ in 0..<6 {
            delays.append(schedule.registerFailure())
        }
        XCTAssertEqual(delays, [60, 120, 240, 300, 300, 300])
        XCTAssertEqual(schedule.failures, 6)
    }

    func testSuccessResetsTheBackoff() {
        var schedule = RetrySchedule()
        _ = schedule.registerFailure()
        _ = schedule.registerFailure()
        schedule.registerSuccess()
        XCTAssertTrue(schedule.isHealthy)
        XCTAssertEqual(schedule.registerFailure(), 60, "a device that came back starts over")
    }
}
