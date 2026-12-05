import Foundation

/// Reassembles one SCP reply that the device split across several notifications.
///
/// A notification is not a frame. The ATT MTU decides how many bytes arrive at once
/// (the default of 23 leaves 20 for data), and the counter block is a 29-byte frame,
/// so the device sends it as two notifications. Each one starts with a marker byte
/// that is *not* part of the frame: `0x00` means "this is the whole frame" and `0x01`
/// means "more follows". That is why the marker is outside the CRC-8 range, which
/// covers `byte 2 … the last frame byte` and nothing before it.
///
/// Treating each notification as a frame is therefore fatal for exactly one read: the
/// fragment fails the `raw[0] == 0x00` check *and* the checksum, is logged as
/// undecodable, and the request above it waits out its timeout. Short replies —
/// scalars, acknowledgements, text — fit in one notification and keep working, which
/// is how the bug stayed invisible while the counters never once read.
struct IQOSFragmentBuffer {
    enum Outcome: Equatable {
        /// A complete frame: the marker was `0x00` and the buffered bytes built one.
        case frame(IQOSFrame)
        /// A fragment was taken; the rest is still coming.
        case waiting
        /// The marker said "done" but the bytes are not a valid frame. `raw` is what
        /// was buffered, so the log can show it without the caller keeping a copy.
        case undecodable([UInt8])
    }

    /// Payload bytes a burst may accumulate before it is given up on. One frame is at
    /// most 14 bytes of text or 24 of block payload, so this is four times the largest
    /// reply the firmware sends; a device that keeps claiming more is out of spec and
    /// holding the buffer open would stall every later read on this link.
    static let capacity = 128

    private var buffered: [UInt8] = []

    /// True when a reply is partially received, i.e. the next notification continues
    /// this one rather than starting something new.
    var isAssembling: Bool { !buffered.isEmpty }

    mutating func reset() {
        buffered.removeAll(keepingCapacity: true)
    }

    /// Feed one notification and say what it completed, if anything.
    mutating func accept(_ notification: [UInt8]) -> Outcome {
        guard let marker = notification.first else { return .waiting }

        buffered.append(contentsOf: notification.dropFirst())
        if marker != 0x00 {
            // More to come. A burst that never ends must not swallow the link.
            guard buffered.count <= Self.capacity else {
                let raw = buffered
                reset()
                return .undecodable(raw)
            }
            return .waiting
        }

        // The frame the parser expects starts with the `00` the marker replaced.
        let raw = [0x00] + buffered
        reset()
        guard let frame = IQOSFrame(raw: raw) else { return .undecodable(raw) }
        return .frame(frame)
    }
}
