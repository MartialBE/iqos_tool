import XCTest
@testable import iqos_tool

/// The lock length is typed now, so it can arrive as anything a number pad produces. The
/// invariant: whatever is typed, the setting ends up holding a length the device will
/// accept, and a field that was cleared does not silently reset the user's choice.
final class HealthLockMinutesTests: XCTestCase {
    func testATypedLengthInsideTheBoundsIsTakenAsIs() {
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: "45", current: 15, maximum: 120), 45)
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: "1", current: 15, maximum: 120), 1)
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: "120", current: 15, maximum: 120), 120)
    }

    func testALengthPastTheMaximumIsCorrectedToIt() {
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: "121", current: 15, maximum: 120), 120)
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: "999945", current: 15, maximum: 120), 120)
    }

    func testZeroBecomesTheShortestLockRatherThanNoLock() {
        // Zero would mean "lock for no time", which is the switch's job, not the field's.
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: "0", current: 45, maximum: 120), 1)
    }

    func testAnEmptyOrUnreadableFieldKeepsTheLengthThatWasSet() {
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: "", current: 45, maximum: 120), 45)
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: "abc", current: 45, maximum: 120), 45)
    }

    func testDigitsAreReadOutOfWhateverElseTheFieldHolds() {
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: " 30 ", current: 45, maximum: 120), 30)
        XCTAssertEqual(HealthLockPolicy.minutes(fromText: "45 min", current: 15, maximum: 120), 45)
    }

    func testANumberTooLongForAnIntegerIsPastTheMaximum() {
        XCTAssertEqual(
            HealthLockPolicy.minutes(fromText: "9999999999999999999999", current: 45, maximum: 120),
            120
        )
    }
}
