import XCTest
@testable import iqos_tool

/// Two boundaries decide how long a device is left alone, and both were guessed from
/// the same diagnostics: the window after a lock write in which a failure is the
/// firmware rebuilding its link rather than a fault, and the rule that only a
/// backgrounded app hands its link back as a pending connect.
///
/// What these pin down is that a lock write never turns into a retry storm, and that a
/// foreground pass never arms an attempt it would then have to adopt.
final class LinkPolicyTests: XCTestCase {
    func testADeviceWithNoLockWriteIsNeverRebuilding() {
        XCTAssertFalse(LinkPolicy.isRebuilding(afterLockWrite: nil))
    }

    func testAFailureRightAfterALockWriteIsTheRebuildWindow() {
        let wrote = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(LinkPolicy.isRebuilding(afterLockWrite: wrote, now: wrote))
        XCTAssertTrue(
            LinkPolicy.isRebuilding(afterLockWrite: wrote, now: wrote.addingTimeInterval(19)),
            "the slowest unlock-driven drop in the diagnostics was 19s"
        )
        XCTAssertTrue(
            LinkPolicy.isRebuilding(afterLockWrite: wrote, now: wrote.addingTimeInterval(119))
        )
    }

    func testTheWindowEndsExactlyAtItsBoundary() {
        let wrote = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(
            LinkPolicy.isRebuilding(
                afterLockWrite: wrote,
                now: wrote.addingTimeInterval(LinkPolicy.rebuildWindow)
            ),
            "at the boundary the failure belongs to the device again"
        )
        XCTAssertFalse(
            LinkPolicy.isRebuilding(
                afterLockWrite: wrote,
                now: wrote.addingTimeInterval(LinkPolicy.rebuildWindow + 1)
            )
        )
    }

    func testTheWindowDoesNotSwallowAFutureTimestamp() {
        let wrote = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertFalse(
            LinkPolicy.isRebuilding(afterLockWrite: wrote, now: wrote.addingTimeInterval(-30)),
            "a clock that moved backwards must not make every failure look expected"
        )
    }

    func testTheRebuildWaitCoversTheFastestObservedRecovery() {
        // 3m00s was the quickest the device came back after a lock-driven drop, so a
        // retry before that is a request it cannot answer.
        XCTAssertGreaterThanOrEqual(LinkPolicy.rebuildDelay, 180)
        XCTAssertLessThanOrEqual(LinkPolicy.rebuildDelay, RetrySchedule.cap)
    }

    func testOnlyABackgroundedAutoRefreshDeviceIsArmed() {
        XCTAssertTrue(
            LinkPolicy.shouldArmAfterPass(
                backgroundRefreshEnabled: true,
                autoRefreshEnabled: true,
                isBackground: true
            )
        )
        XCTAssertFalse(
            LinkPolicy.shouldArmAfterPass(
                backgroundRefreshEnabled: true,
                autoRefreshEnabled: true,
                isBackground: false
            ),
            "arming in the foreground makes the next read adopt a connect it never issued"
        )
        XCTAssertFalse(
            LinkPolicy.shouldArmAfterPass(
                backgroundRefreshEnabled: false,
                autoRefreshEnabled: true,
                isBackground: true
            )
        )
        XCTAssertFalse(
            LinkPolicy.shouldArmAfterPass(
                backgroundRefreshEnabled: true,
                autoRefreshEnabled: false,
                isBackground: true
            )
        )
    }
}
