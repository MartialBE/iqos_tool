import XCTest
@testable import iqos_tool

/// Fixtures are real captures from an IQOS ILUMA i ONE
/// (product code `42PT`, firmware `IQOS 4.1M SW v145.4.3`).
///
/// Frames marked *synthetic* are not something this device ever sent: it refuses
/// those registers (see `testRefusedRegistersSurfaceAsUnsupported`). They exist
/// only to pin the parser's bit layout for the models that do answer.
final class IQOSProtocolTests: XCTestCase {
    private func frame(_ bytes: [UInt8]) throws -> IQOSFrame {
        try XCTUnwrap(IQOSFrame(raw: bytes), "frame should decode")
    }

    // MARK: - Frame decoding

    func testDecodesRegisterAndRejectsBadCRC() throws {
        // Capture: `get(0xC9, 0x86)`, the 24 byte lifetime counter block.
        let captured = try frame([
            0x00, 0x08, 0x8E, 0x21,
            0xA3, 0x17, 0x00, 0x00, 0xA3, 0x17, 0xCC, 0x39, 0x3C, 0x00, 0x8F,
            0x3D, 0x01, 0x00, 0x12, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x9B
        ])
        XCTAssertEqual(captured.register, 0x86)
        XCTAssertEqual(captured.networkEcho, 0x08)
        XCTAssertEqual(captured.payload.count, 24)
        XCTAssertEqual(captured.raw.count, 29)

        // The same frame with a corrupted CRC must not decode.
        var corrupted = captured.raw
        corrupted[corrupted.count - 1] = 0x00
        XCTAssertNil(IQOSFrame(raw: corrupted))
    }

    /// The CRC covers byte 2 up to the byte *before* the checksum. Including the
    /// trailing byte, or excluding the last payload byte, rejects every real
    /// frame, so both directions are pinned here.
    func testChecksumCoversHeaderThroughLastPayloadByte() throws {
        XCTAssertNoThrow(
            try frame([0x00, 0xC0, 0x84, 0x24, 0x3C, 0x00, 0x00, 0x00, 0xE2])
        )
        // CRC computed over `...payload` without the final payload byte.
        XCTAssertNil(IQOSFrame(raw: [0x00, 0xC0, 0x84, 0x24, 0x3C, 0x00, 0x00, 0x00, 0x00]))
        // Truncated frame.
        XCTAssertNil(IQOSFrame(raw: [0x00, 0xC0, 0x84]))
        // Frames that do not start with the `0x00` prefix.
        XCTAssertNil(IQOSFrame(raw: [0x01, 0xC0, 0x84, 0x24, 0x3C, 0x00, 0x00, 0x00, 0xE2]))
    }

    /// The net byte is echoed in a device specific encoding, so decoding must not
    /// depend on it: net `0xC0` echoes `0xC0`, `0xC9` echoes `0x08`, `0xD2` echoes `0x51`.
    func testDecodesAcrossNetworkEchoes() throws {
        let c0 = try frame([0x00, 0xC0, 0x84, 0x24, 0x3C, 0x00, 0x00, 0x00, 0xE2])
        let c9 = try frame([0x00, 0x08, 0x87, 0x20, 0x85, 0x09, 0x00, 0x00, 0x12])
        let d2 = try frame([0x00, 0x51, 0x84, 0x22, 0x34, 0x32, 0x50, 0x54, 0x89])

        XCTAssertEqual(c0.register, 0x90)
        XCTAssertEqual(c9.register, 0x83)
        XCTAssertEqual(d2.register, 0x88)
        XCTAssertEqual(c0.networkEcho, 0xC0)
        XCTAssertEqual(c9.networkEcho, 0x08)
        XCTAssertEqual(d2.networkEcho, 0x51)
    }

    // MARK: - Counters

    /// Lifetime counters are 32-bit: on this device puffs straddle the 16-bit
    /// boundary, so a 16-bit read silently truncates to 15759 instead of 81295.
    func testParsesLifetimeCounters() throws {
        let counters = try IQOSProtocolParser.counters(
            from: frame([
                0x00, 0x08, 0x8E, 0x21,
                0xA3, 0x17, 0x00, 0x00, 0xA3, 0x17, 0xCC, 0x39, 0x3C, 0x00, 0x8F,
                0x3D, 0x01, 0x00, 0x12, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
                0x9B
            ])
        )

        XCTAssertEqual(counters.sticks, 6051)
        XCTAssertEqual(counters.puffs, 81295)
        XCTAssertEqual(counters.usageSeconds, 986_739)
        XCTAssertEqual(try XCTUnwrap(counters.puffsPerStick), 13.4, accuracy: 0.05)
    }

    func testCounterBlockRejectsRejectionFrame() throws {
        let rejection = try frame([0x00, 0x08, 0xA6, 0x23, 0x02, 0x00, 0x00, 0x00, 0xCF])
        XCTAssertTrue(rejection.isRejection)
        XCTAssertEqual(rejection.rejectionCode, 2)
        XCTAssertThrowsError(try IQOSProtocolParser.counters(from: rejection))
    }

    // MARK: - Scalars

    func testParsesVoltageAndTemperature() throws {
        XCTAssertEqual(
            try IQOSProtocolParser.voltage(from: frame([0x00, 0x08, 0x87, 0x20, 0x71, 0x09, 0x00, 0x00, 0x49])),
            2.417,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            try IQOSProtocolParser.temperature(from: frame([0x00, 0xC0, 0x84, 0x21, 0xEE, 0x05, 0x00, 0x00, 0x2E])),
            15.18,
            accuracy: 0.001
        )
    }

    func testParsesBatteryPercentage() throws {
        let battery = try frame([0x00, 0xC0, 0x84, 0x24, 0x3C, 0x00, 0x00, 0x00, 0xE2])
        XCTAssertEqual(battery.register, 0x90)
        XCTAssertEqual(battery.uint16(at: 0), 60)
    }

    func testParsesSerialAndProductCode() throws {
        XCTAssertEqual(
            try IQOSProtocolParser.productNumber(
                from: frame([
                    0x00, 0xC0, 0x88, 0x03,
                    0x54, 0x53, 0x4E, 0x30, 0x30, 0x30, 0x30, 0x46, 0x41, 0x4B, 0x45, 0x30, 0x30, 0x31,
                    0x77
                ])
            ),
            "TSN0000FAKE001"
        )
        XCTAssertEqual(
            try IQOSProtocolParser.productNumber(from: frame([0x00, 0x51, 0x84, 0x22, 0x34, 0x32, 0x50, 0x54, 0x89])),
            "42PT"
        )
    }

    /// The firmware block carries no year; `91 04 03` must decode to 145.4.3 to
    /// agree with the GATT software revision string `IQOS 4.1M SW v145.4.3`.
    func testParsesFirmwareVersion() throws {
        let firmware = try IQOSProtocolParser.firmwareVersion(
            from: frame([
                0x00, 0xC0, 0x88, 0x00,
                0x16, 0x00, 0x91, 0x04, 0x03, 0xAA, 0x87, 0xC0, 0x01, 0x11, 0x09, 0x02, 0x00, 0x06,
                0x3D
            ])
        )
        XCTAssertEqual(firmware.major, 145)
        XCTAssertEqual(firmware.minor, 4)
        XCTAssertEqual(firmware.patch, 3)
        XCTAssertEqual(firmware.description, "v145.4.3")
    }

    // MARK: - Settings

    /// Synthetic: this device refuses FlexPuff. The payload is `selector flag 00 00`,
    /// so only `payload[1]` may drive the result.
    func testParsesFlexPuff() throws {
        XCTAssertTrue(
            try IQOSProtocolParser.flexPuffEnabled(
                from: frame([0x00, 0x51, 0x85, 0x22, 0x03, 0x01, 0x00, 0x00, 0x90])
            )
        )
        XCTAssertFalse(
            try IQOSProtocolParser.flexPuffEnabled(
                from: frame([0x00, 0x51, 0x85, 0x22, 0x03, 0x00, 0x00, 0x00, 0xFB])
            )
        )
    }

    /// Synthetic: Auto Start and Pause Mode share register `0xC9/0x93` and are told
    /// apart by the echoed setting id, which a reply must not be allowed to swap.
    func testParsesSharedGestureRegister() throws {
        let autoStartOn = try frame([0x00, 0xC0, 0x87, 0x24, 0x01, 0x01, 0x00, 0x00, 0xA5])
        XCTAssertTrue(
            try IQOSProtocolParser.gestureFlag(
                from: autoStartOn,
                selector: IQOSProtocol.Selector.autoStart,
                label: "Auto Start"
            )
        )

        let pauseModeOff = try frame([0x00, 0xC0, 0x87, 0x24, 0x02, 0x00, 0x00, 0x00, 0xF4])
        XCTAssertFalse(
            try IQOSProtocolParser.gestureFlag(
                from: pauseModeOff,
                selector: IQOSProtocol.Selector.pauseMode,
                label: "Pause Mode"
            )
        )

        // A Pause Mode reply must not be accepted as an Auto Start reply.
        XCTAssertThrowsError(
            try IQOSProtocolParser.gestureFlag(
                from: autoStartOn,
                selector: IQOSProtocol.Selector.pauseMode,
                label: "Pause Mode"
            )
        )
    }

    /// Registers the firmware refuses must surface as `unsupported`, not as a
    /// decode failure or as a silent nil. Both fixtures are real refusals.
    func testRefusedRegistersSurfaceAsUnsupported() throws {
        // Brightness `0xC0/0x8E`, refused with code 2.
        let brightness = try frame([0x00, 0xC0, 0xA6, 0x23, 0x02, 0x00, 0x00, 0x00, 0xCF])
        XCTAssertTrue(brightness.isRejection)
        XCTAssertThrowsError(try IQOSProtocolParser.brightness(from: brightness, isPercent: false)) { error in
            guard case IQOSError.unsupported = error else {
                return XCTFail("expected .unsupported, got \(error)")
            }
        }

        // FlexPuff `0xD2/0x89`, refused with code 3.
        let flexPuff = try frame([0x00, 0x51, 0xA5, 0x22, 0x03, 0x00, 0x00, 0x00, 0xC0])
        XCTAssertEqual(flexPuff.rejectionCode, 3)
        XCTAssertThrowsError(try IQOSProtocolParser.flexPuffEnabled(from: flexPuff)) { error in
            guard case IQOSError.unsupported = error else {
                return XCTFail("expected .unsupported, got \(error)")
            }
        }
    }

    // MARK: - Frame construction

    func testBuildsRequestsMatchingCapture() {
        XCTAssertEqual(
            IQOSProtocol.read(Register(network: 0xC9, address: 0x86)),
            [0x00, 0xC9, 0x02, 0x21, 0xCD]
        )
        XCTAssertEqual(
            IQOSProtocol.read(Register(network: 0xC0, address: 0x90)),
            [0x00, 0xC0, 0x00, 0x24, 0xFC]
        )
        XCTAssertEqual(
            IQOSProtocol.read(Register(network: 0xC9, address: 0x83)),
            [0x00, 0xC9, 0x03, 0x20, 0xDF]
        )
        XCTAssertEqual(
            IQOSProtocol.read(Register(network: 0xD2, address: 0x88)),
            [0x00, 0xD2, 0x00, 0x22, 0xEE]
        )
        XCTAssertEqual(
            IQOSProtocol.read(
                Register(network: 0xC0, address: 0x93),
                selector: IQOSProtocol.Selector.autoStart
            ),
            [0x00, 0xC0, 0x07, 0x24, 0x01, 0x00, 0x00, 0x00, 0x22]
        )
    }

    /// The request carries the register in the same two bytes a reply echoes, so a
    /// reply synthesized from each builder output must decode back to that register.
    /// This pins the address split (`a_lo = address & 3`, `a_hi = address >> 2`).
    func testRequestRegisterEncodingRoundTrips() throws {
        let registers = [
            IQOSProtocol.voltageRegister,
            IQOSProtocol.temperatureRegister,
            IQOSProtocol.countersRegister,
            IQOSProtocol.serialRegister,
            IQOSProtocol.productCodeRegister,
            IQOSProtocol.firmwareRegister
        ]
        for register in registers {
            let request = IQOSProtocol.read(register)
            XCTAssertEqual(request[2] & 0x03, register.addressLow)
            XCTAssertEqual(request[3], register.addressHigh)

            // Rebuild a minimal reply: `80 | a_lo`, echoed a_hi, one payload byte.
            var reply: [UInt8] = [0x00, register.network, 0x80 | register.addressLow, register.addressHigh, 0x00]
            reply.append(IQOSProtocol.crc8(reply[2...]))
            XCTAssertEqual(try frame(reply).register, register.address)
        }
    }

    func testModelDetectionOrder() {
        XCTAssertEqual(IQOSDeviceModel(localName: "IQOS ILUMA i PRIME"), .ilumaIPrime)
        XCTAssertEqual(IQOSDeviceModel(localName: "IQOS ILUMA i ONE"), .ilumaIOne)
        XCTAssertEqual(IQOSDeviceModel(localName: "IQOS ILUMA PRIME"), .ilumaPrime)
    }

    // MARK: - ILUMA i ONE register map

    /// Every frame below was accepted or produced by an ILUMA i ONE (`4PT`,
    /// firmware `IQOS 4.1M SW v145.4.3`) on 2026-12-03. Brightness and the
    /// gesture block answer on network `0xC0` on this device; the holder
    /// equivalents on `0xC9` are refused with rejection code 2.
    func testIlumaIOneFramesMatchCapture() {
        let registers = IQOSProtocol.FamilyRegisters.registers(for: .ilumaIOne)

        XCTAssertEqual(IQOSProtocol.read(registers.brightness), [0x00, 0xC0, 0x00, 0x24, 0xFC])
        XCTAssertEqual(
            IQOSProtocol.write(
                registers.brightness,
                value: [IQOSProtocol.Brightness.highPercent, 0x00, 0x00, 0x00]
            ),
            [0x00, 0xC0, 0x44, 0x24, 0x64, 0x00, 0x00, 0x00, 0x34]
        )
        XCTAssertEqual(
            IQOSProtocol.write(
                registers.brightness,
                value: [IQOSProtocol.Brightness.lowPercent, 0x00, 0x00, 0x00]
            ),
            [0x00, 0xC0, 0x44, 0x24, 0x1E, 0x00, 0x00, 0x00, 0x9A]
        )

        XCTAssertEqual(
            IQOSProtocol.read(registers.gesture, selector: IQOSProtocol.Selector.autoStart),
            [0x00, 0xC0, 0x07, 0x24, 0x01, 0x00, 0x00, 0x00, 0x22]
        )
        XCTAssertEqual(
            IQOSProtocol.write(
                registers.gesture,
                value: [IQOSProtocol.Selector.autoStart, 0x01, 0x00, 0x00]
            ),
            [0x00, 0xC0, 0x47, 0x24, 0x01, 0x01, 0x00, 0x00, 0x3F]
        )
        XCTAssertEqual(
            IQOSProtocol.write(
                registers.gesture,
                value: [IQOSProtocol.Selector.autoStart, 0x00, 0x00, 0x00]
            ),
            [0x00, 0xC0, 0x47, 0x24, 0x01, 0x00, 0x00, 0x00, 0x54]
        )

        XCTAssertEqual(IQOSProtocol.read(registers.lock), [0x00, 0xC0, 0x00, 0x04, 0x1C])
        XCTAssertEqual(
            IQOSProtocol.write(registers.lock, value: IQOSProtocol.lockValue),
            [0x00, 0xC0, 0x44, 0x04, 0x02, 0xFF, 0x00, 0x00, 0x5A]
        )
        XCTAssertEqual(
            IQOSProtocol.write(registers.lock, value: IQOSProtocol.unlockValue),
            [0x00, 0xC0, 0x44, 0x04, 0x00, 0x00, 0x00, 0x00, 0x5D]
        )

        // FlexPuff stays on the holder network even for this one-piece device:
        // writing `0xD2/0x89` selector 3 is the only settings write that worked
        // unchanged here, and `0xC9/0x89` mirrors it.
        XCTAssertEqual(
            IQOSProtocol.write(
                IQOSProtocol.flexPuffRegister,
                value: [IQOSProtocol.Selector.flexPuff, 0x01, 0x00, 0x00]
            ),
            [0x00, 0xD2, 0x45, 0x22, 0x03, 0x01, 0x00, 0x00, 0x0A]
        )
    }

    /// The device answers an accepted write with type 0 and a refused one with
    /// type 9. Both fixtures are real replies to the Auto Start and FlexPuff
    /// writes; telling them apart is what stops a refused setting from reporting
    /// success.
    func testWriteVerdictRoundTrips() throws {
        let accepted = try frame([0x00, 0xC0, 0xC3, 0x24, 0x2E])
        XCTAssertEqual(accepted.kind, .acknowledgement)
        XCTAssertFalse(accepted.isRejection)
        XCTAssertEqual(accepted.register, 0x93)

        let flexPuffAccepted = try frame([0x00, 0x51, 0xC1, 0x22, 0x16])
        XCTAssertEqual(flexPuffAccepted.kind, .acknowledgement)
        XCTAssertEqual(flexPuffAccepted.register, 0x89)

        // Writing selector 4 (Smart Gesture) to `C0/0x93`: rejection code 259.
        let refused = try frame([0x00, 0xC0, 0xE7, 0x24, 0x03, 0x01, 0x00, 0x00, 0xC4])
        XCTAssertEqual(refused.kind, .rejection(code: 259))
        XCTAssertEqual(refused.register, 0x93)
        XCTAssertThrowsError(
            try CoreBluetoothIQOSTransport.throwIfRefused(refused, command: [0x00, 0xC0, 0x47, 0x24])
        ) { error in
            guard case IQOSError.unsupported = error else {
                return XCTFail("expected .unsupported, got \(error)")
            }
        }
    }

    /// The percentage register holds `0…100`, but the UI offers two presets, so a
    /// read maps onto the nearer one - including the factory value of 60 that the
    /// device reports before the app ever wrote to it.
    func testBrightnessPercentMapsToNearestPreset() throws {
        let high = try frame([0x00, 0xC0, 0x84, 0x24, 0x64, 0x00, 0x00, 0x00, 0xAE])
        XCTAssertEqual(try IQOSProtocolParser.brightness(from: high, isPercent: true), .high)

        let low = try frame([0x00, 0xC0, 0x84, 0x24, 0x1E, 0x00, 0x00, 0x00, 0x00])
        XCTAssertEqual(try IQOSProtocolParser.brightness(from: low, isPercent: true), .low)

        let factory = try frame([0x00, 0xC0, 0x84, 0x24, 0x3C, 0x00, 0x00, 0x00, 0xE2])
        XCTAssertEqual(try IQOSProtocolParser.brightness(from: factory, isPercent: true), .low)

        let outOfRange = try frame([0x00, 0xC0, 0x84, 0x24, 0x65, 0x00, 0x00, 0x00, 0xB8])
        XCTAssertThrowsError(try IQOSProtocolParser.brightness(from: outOfRange, isPercent: true))
    }

    /// The lock flag is committed by reading the register after writing it, and
    /// the reply carries the flag in its first payload byte.
    func testLockFlagRoundTrips() throws {
        let locked = try frame([0x00, 0xC0, 0x84, 0x04, 0x02, 0xFF, 0x00, 0x00, 0xC0])
        XCTAssertEqual(locked.register, 0x10)
        XCTAssertNotEqual(locked.payload.first, 0x00)

        let unlocked = try frame([0x00, 0xC0, 0x84, 0x04, 0x00, 0x00, 0x00, 0x00, 0xC7])
        XCTAssertEqual(unlocked.payload.first, 0x00)
    }

    /// One-piece models answer on `0xC0` where holder models answer on `0xC9`;
    /// `0xC0/0x8E` and `0xC9/0x93` are refused here, which is why the map has to
    /// follow the model instead of being a single global constant.
    func testFamilyRegistersFollowTheDevice() {
        let onePiece = IQOSProtocol.FamilyRegisters.registers(for: .ilumaIOne)
        XCTAssertEqual(onePiece.brightness, Register(network: 0xC0, address: 0x90))
        XCTAssertEqual(onePiece.gesture, Register(network: 0xC0, address: 0x93))
        XCTAssertEqual(onePiece.lock, Register(network: 0xC0, address: 0x10))
        XCTAssertTrue(onePiece.brightnessIsPercent)

        let holder = IQOSProtocol.FamilyRegisters.registers(for: .ilumaI)
        XCTAssertEqual(holder.brightness, Register(network: 0xC0, address: 0x8E))
        XCTAssertEqual(holder.gesture, Register(network: 0xC9, address: 0x93))
        XCTAssertFalse(holder.brightnessIsPercent)
    }

    /// Capabilities must match what the firmware answers on ILUMA i ONE.
    func testCapabilityTableMatchesHardware() {
        XCTAssertTrue(IQOSDeviceModel.ilumaIOne.supports(.brightness))
        XCTAssertTrue(IQOSDeviceModel.ilumaIOne.supports(.autoStart))
        XCTAssertTrue(IQOSDeviceModel.ilumaIOne.supports(.flexPuff))
        XCTAssertTrue(IQOSDeviceModel.ilumaIOne.supports(.deviceLock))

        XCTAssertFalse(IQOSDeviceModel.ilumaIOne.supports(.smartGesture))
        XCTAssertFalse(IQOSDeviceModel.ilumaIOne.supports(.vibration))
        XCTAssertFalse(IQOSDeviceModel.ilumaIOne.supports(.flexBattery))
        XCTAssertFalse(IQOSDeviceModel.ilumaIOne.supports(.chargeStartVibration))

        XCTAssertTrue(IQOSDeviceModel.ilumaI.supports(.flexPuff))
        XCTAssertTrue(IQOSDeviceModel.ilumaIPrime.supports(.flexPuff))
        XCTAssertFalse(IQOSDeviceModel.ilumaOne.supports(.flexPuff))
    }
}
