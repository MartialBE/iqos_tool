import XCTest
@testable import iqos_tool

/// A backup is the only way data leaves the phone, so what it contains and what
/// importing it twice does are pinned here.
final class BackupTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 12) -> Date {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = day
        components.hour = hour
        return calendar.date(from: components)!
    }

    private func makeLedger() -> UsageLedger {
        var ledger = UsageLedger.empty
        ledger.record(counters: LifetimeCounters(sticks: 50, puffs: 700, heatingSeconds: 5_000),
                      id: "B1", name: "Desk", model: .ilumaIOne, pricePerStick: 1.6,
                      date: date(2, 8), calendar: calendar)
        ledger.record(counters: LifetimeCounters(sticks: 53, puffs: 745, heatingSeconds: 5_400),
                      id: "B1", name: "Desk", model: .ilumaIOne, pricePerStick: 1.6,
                      date: date(2, 20), calendar: calendar)
        return ledger
    }

    private func makeBackup() -> BackupPayload {
        BackupPayload(
            appVersion: "test",
            ledger: makeLedger(),
            devices: [KnownDevice(id: "B1", name: "IQOS ILUMA i ONE", customName: "Desk", model: .ilumaIOne)],
            settings: AppSettings(),
            pendingActions: []
        )
    }

    func testRoundTripKeepsUsage() throws {
        let decoded = try BackupPayload.decode(makeBackup().encoded())

        XCTAssertEqual(decoded.ledger.device(id: "B1")?.totals.sticks, 3)
        XCTAssertEqual(decoded.ledger.device(id: "B1")?.totals.puffs, 45)
        XCTAssertEqual(decoded.devices.first?.customName, "Desk")
    }

    func testMergingTheSameFileTwiceDoesNotDoubleCount() {
        let payload = makeBackup()
        var ledger = UsageLedger.empty
        var devices: [KnownDevice] = []

        payload.merged(into: &ledger, devices: &devices)
        payload.merged(into: &ledger, devices: &devices)

        XCTAssertEqual(ledger.device(id: "B1")?.totals.sticks, 3)
        XCTAssertEqual(ledger.device(id: "B1")?.totals.puffs, 45)
        XCTAssertEqual(devices.count, 1)
    }

    func testMergeKeepsLocalUsageAndReplaceDoesNot() {
        let payload = makeBackup()
        var ledger = UsageLedger.empty
        var devices: [KnownDevice] = []
        ledger.record(counters: LifetimeCounters(sticks: 10, puffs: 100, heatingSeconds: 900),
                      id: "LOCAL", name: "Local", model: .ilumaIOne, pricePerStick: nil,
                      date: date(3, 9), calendar: calendar)

        payload.merged(into: &ledger, devices: &devices)
        XCTAssertEqual(ledger.devices.count, 2, "merge is additive")

        var settings = AppSettings()
        settings.packPrice = 99
        payload.replacing(ledger: &ledger, devices: &devices, settings: &settings)
        XCTAssertEqual(ledger.devices.count, 1, "replace drops what this phone had")
        XCTAssertEqual(settings.packPrice, 0, "replace takes the file's settings")
    }

    func testNewerFormatAndGarbageAreRefused() {
        var future = makeBackup()
        future.version = BackupPayload.currentVersion + 1

        XCTAssertThrowsError(try BackupPayload.decode(future.encoded()))
        XCTAssertThrowsError(try BackupPayload.decode(Data("not a backup".utf8)))
    }
}
