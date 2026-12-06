import XCTest
@testable import iqos_tool

/// The countdown is a pure function of a deadline and the current time, which is what
/// lets the view tick it with `TimelineView` instead of waiting for a status update.
final class HealthLockCountdownTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    func testCountdownFormatsMinutesAndSeconds() {
        XCTAssertEqual(HealthLockPolicy.countdown(until: base.addingTimeInterval(125), now: base), "2:05")
        XCTAssertEqual(HealthLockPolicy.countdown(until: base.addingTimeInterval(59), now: base), "0:59")
        XCTAssertEqual(HealthLockPolicy.countdown(until: base.addingTimeInterval(600), now: base), "10:00")
    }

    func testCountdownTicksWithTheClock() {
        let deadline = base.addingTimeInterval(120)
        let values = (0..<3).map { offset in
            HealthLockPolicy.countdown(until: deadline, now: base.addingTimeInterval(Double(offset)))
        }
        XCTAssertEqual(values, ["2:00", "1:59", "1:58"])
    }

    func testCountdownClampsAtZeroAfterTheDeadline() {
        let deadline = base.addingTimeInterval(30)
        XCTAssertEqual(HealthLockPolicy.countdown(until: deadline, now: base.addingTimeInterval(30)), "0:00")
        XCTAssertEqual(HealthLockPolicy.countdown(until: deadline, now: base.addingTimeInterval(900)), "0:00")
    }

    /// A lock whose window passed must not be shown as if it were still running.
    func testExpiredStateReportsNothingRemaining() {
        let deadline = base.addingTimeInterval(60)
        let state = HealthLockState(deviceID: "A", lockedAt: base, unlocksAt: deadline, isApplied: true)
        XCTAssertEqual(state.remaining(now: base), 60)
        XCTAssertFalse(state.isExpired(now: base), "still running at its own start")
        XCTAssertEqual(state.remaining(now: deadline), 0)
        XCTAssertTrue(state.isExpired(now: deadline), "a window that ended is over")
        XCTAssertTrue(state.isExpired(now: base.addingTimeInterval(90)))
    }
}
