import XCTest
@testable import iqos_tool

/// The SCP control channel splits a reply across notifications when it does not fit
/// one ATT payload, and a notification therefore starts with a marker byte that is not
/// part of the frame: `0x00` ends a frame, `0x01` says more follows.
///
/// The fixtures are the two notifications a real ILUMA i ONE sent in place of the
/// `0x86` counter block, copied out of `test/iqos-diagnostics-2026-12-05 3.txt` where
/// both were logged as "Dropped undecodable frame". Reading each as a frame rejects a
/// reply that was complete, and the counters then never recorded at all.
final class IQOSFragmentTests: XCTestCase {
    /// `01 08 8e 21` then the first 16 payload bytes: header, marker `0x01`.
    private let firstFragment: [UInt8] = [
        0x01, 0x08, 0x8e, 0x21,
        0x00, 0x17, 0x00, 0x00, 0x00, 0x17, 0x09, 0x26,
        0x3a, 0x00, 0xb4, 0x2e, 0x01, 0x00, 0x12, 0x00
    ]

    /// The last 8 payload bytes and the checksum, marker `0x00`.
    private let lastFragment: [UInt8] = [
        0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x6f
    ]

    func testSplitCounterBlockReassemblesIntoOneFrame() {
        var buffer = IQOSFragmentBuffer()

        XCTAssertEqual(buffer.accept(firstFragment), .waiting)
        XCTAssertTrue(buffer.isAssembling)

        guard case let .frame(frame) = buffer.accept(lastFragment) else {
            return XCTFail("the two notifications are one reply and must decode")
        }
        XCTAssertEqual(frame.register, 0x86)
        XCTAssertEqual(frame.kind, .block)
        XCTAssertEqual(frame.raw.count, 29, "header, 24 payload bytes and the checksum")
    }

    func testReassembledBlockStillCarriesTheLifetimeCounters() throws {
        var buffer = IQOSFragmentBuffer()
        _ = buffer.accept(firstFragment)
        guard case let .frame(frame) = buffer.accept(lastFragment) else {
            return XCTFail("the two notifications are one reply and must decode")
        }

        // The same totals the diagnostics export reports for this device: 5888 sticks,
        // 77492 puffs, 952706 seconds of heating.
        let counters = try IQOSProtocolParser.counters(from: frame)
        XCTAssertEqual(counters.sticks, 5888)
        XCTAssertEqual(counters.puffs, 77492)
        XCTAssertEqual(counters.usageSeconds, 952706)
    }

    func testSingleNotificationIsUnchanged() {
        // A write acknowledgement: `00 C0 04 24` plus CRC-8 over `04 24`.
        let acknowledgement: [UInt8] = [0x00, 0xC0, 0x04, 0x24, 0xA8]
        var buffer = IQOSFragmentBuffer()

        guard case let .frame(frame) = buffer.accept(acknowledgement) else {
            return XCTFail("a five-byte reply is one notification and must decode")
        }
        XCTAssertEqual(frame.raw, acknowledgement)
        XCTAssertFalse(buffer.isAssembling)
    }

    func testFrameThatNeverEndsIsDroppedInsteadOfHeldForever() {
        var buffer = IQOSFragmentBuffer()
        let fragment = [0x01] + [UInt8](repeating: 0x00, count: 19)

        // Every notification claims another is coming. The buffer has to give up rather
        // than grow without bound, or the next read on this link parses its reply onto
        // the end of this one.
        var taken = 0
        while taken + fragment.count - 1 <= IQOSFragmentBuffer.capacity {
            XCTAssertEqual(buffer.accept(fragment), .waiting)
            taken += fragment.count - 1
            XCTAssertTrue(buffer.isAssembling)
        }

        guard case let .undecodable(raw) = buffer.accept(fragment) else {
            return XCTFail("a burst past the capacity is not a frame")
        }
        XCTAssertGreaterThan(raw.count, IQOSFragmentBuffer.capacity)
        XCTAssertFalse(buffer.isAssembling, "the buffer is empty, so the next reply starts clean")
    }

    func testResetForgetsAHalfReceivedReply() {
        var buffer = IQOSFragmentBuffer()
        _ = buffer.accept(firstFragment)
        buffer.reset()

        // A new command starts a new reply: the marker of the next notification has to
        // stand for a whole frame, not for the tail of the abandoned one.
        guard case let .frame(frame) = buffer.accept([0x00, 0xC0, 0x04, 0x24, 0xA8]) else {
            return XCTFail("a fresh notification must decode on its own")
        }
        XCTAssertEqual(frame.raw, [0x00, 0xC0, 0x04, 0x24, 0xA8])
    }
}
