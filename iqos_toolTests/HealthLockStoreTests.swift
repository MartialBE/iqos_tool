import XCTest
@testable import iqos_tool

/// The lock is stored separately from the device status, and the status is only a
/// cache. A relaunch has to find the lock again, or the countdown only appears once
/// the device becomes reachable - the one moment the app cannot create a lock.
final class HealthLockStoreTests: XCTestCase {
    private func makeStore(_ name: String) -> (HealthLockStore, UserDefaults) {
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return (HealthLockStore(defaults: defaults), defaults)
    }

    func testALockSurvivesAFreshStore() {
        let name = "healthlock.tests.survive"
        let (store, defaults) = makeStore(name)
        defer { defaults.removePersistentDomain(forName: name) }

        let deadline = Date(timeIntervalSince1970: 1_800_000_000)
        store.upsert(HealthLockState(deviceID: "A", lockedAt: deadline.addingTimeInterval(-900),
                                     unlocksAt: deadline, isApplied: true))

        // A new instance stands in for the next launch.
        let reopened = HealthLockStore(defaults: defaults)
        XCTAssertEqual(reopened.state(for: "A")?.unlocksAt, deadline)
        XCTAssertEqual(reopened.all().count, 1)
    }

    func testUpsertReplacesOneDeviceAndKeepsTheOthers() {
        let name = "healthlock.tests.upsert"
        let (store, defaults) = makeStore(name)
        defer { defaults.removePersistentDomain(forName: name) }

        let first = Date(timeIntervalSince1970: 1_800_000_000)
        store.upsert(HealthLockState(deviceID: "A", lockedAt: first, unlocksAt: first.addingTimeInterval(900), isApplied: true))
        store.upsert(HealthLockState(deviceID: "B", lockedAt: first, unlocksAt: first.addingTimeInterval(600), isApplied: true))
        store.upsert(HealthLockState(deviceID: "A", lockedAt: first, unlocksAt: first.addingTimeInterval(300), isApplied: true))

        XCTAssertEqual(store.all().count, 2, "one lock per device")
        XCTAssertEqual(store.state(for: "A")?.unlocksAt, first.addingTimeInterval(300))
        XCTAssertEqual(store.state(for: "B")?.unlocksAt, first.addingTimeInterval(600))
    }

    func testRemovingOneDeviceLeavesTheRest() {
        let name = "healthlock.tests.remove"
        let (store, defaults) = makeStore(name)
        defer { defaults.removePersistentDomain(forName: name) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.upsert(HealthLockState(deviceID: "A", lockedAt: now, unlocksAt: now.addingTimeInterval(60), isApplied: true))
        store.upsert(HealthLockState(deviceID: "B", lockedAt: now, unlocksAt: now.addingTimeInterval(60), isApplied: true))
        store.remove(deviceID: "A")

        XCTAssertNil(store.state(for: "A"))
        XCTAssertNotNil(store.state(for: "B"))
    }

    /// A restore replaces the device list, so the old locks would belong to devices
    /// that no longer exist.
    func testRemoveAllClearsEveryLock() {
        let name = "healthlock.tests.removeall"
        let (store, defaults) = makeStore(name)
        defer { defaults.removePersistentDomain(forName: name) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        store.upsert(HealthLockState(deviceID: "A", lockedAt: now, unlocksAt: now.addingTimeInterval(60), isApplied: true))
        store.removeAll()
        XCTAssertTrue(store.all().isEmpty)
    }
}
