# IQOS BLE protocol notes

Reverse-engineering notes for the **IQOS ILUMA i ONE** over Bluetooth LE, as used
by IQ Tool. Everything here is read-only unless a section says otherwise, and
every register value quoted below comes from a capture on the author's own
device (product code `42PT`, firmware `IQOS 4.1M SW v145.4.3`).

The command layer (report framing, `get()` builder, counter offsets) was worked
out by the **[iqos-scope](https://github.com/SabriEzzine/iqos-scope)** project and
shipped in the `iqos` Rust crate v1.1.1. This file records what IQ Tool relies
on, the parts of that crate that are **wrong**, and the details specific to a
BLE transport.

## Device

| Field | Value |
|-------|-------|
| Advertised name | `IQOS ILUMA i ONE` |
| USB VID/PID (for the wired sibling) | `0x2759` / `0x0003` |
| Device Information service | `180A` |
| Vendor service | `DAEBB240-B041-11E4-9E45-0002A5D5C51B` |
| Battery characteristic | `F8A54120-B041-11E4-9BE7-0002A5D5C51B` |
| SCP command/notify characteristic | `E16C6E20-B041-11E4-A4C3-0002A5D5C51B` |

The battery characteristic is a plain GATT read: byte `[2]` is the charge
percentage. It is the **only** value that works without the SCP channel, which is
why battery survives when the command layer is broken.

Everything else goes over the SCP characteristic: write a command frame, receive
the reply as a notification on the same characteristic.

## Framing

Host → device, on the SCP characteristic:

```
00 <network> <class|a_lo> <a_hi> [args…] <crc8>
```

Device → host uses the same shape:

```
00 <network echo> <0x80|class<<2|a_lo> <a_hi> [payload…] <crc8>
```

- The register address is 10 bits split across two bytes: `a_lo = address & 3`
  goes in the low two bits of byte 2, `a_hi = (address >> 2) & 0xFF` is byte 3.
- `crc8` is CRC-8, polynomial `0x07`, init `0`, no reflection, no final XOR,
  computed over **byte 2 up to and including the last payload byte** — that is,
  everything except the leading `00`, the network byte, and the checksum itself.

> **This offset is the single most common bug.** Including the checksum byte in
> the range (`bytes[2...]` in Swift, `data[2:]` in Python) rejects every reply the
> device sends, and because a rejected frame looks like "no answer yet", the
> failure surfaces as a timeout on every register instead of as a decode error.

### Fragmented replies

A notification is not a frame. When a reply does not fit one ATT payload the device
splits it, and every notification then begins with a marker byte that is **not** part
of the frame and is not covered by the CRC:

| marker | meaning |
|--------|---------|
| `0x00` | this notification ends the frame |
| `0x01` | more notifications follow |

A frame is therefore the marker-stripped bytes of consecutive notifications joined
together, and its CRC covers `byte 2 … the last frame byte` of that join. At the
default ATT MTU the payload is 20 bytes and the 29-byte counter block arrives as
20 + 10:

```
01 08 8e 21 00 17 00 00 00 17 09 26 3a 00 b4 2e 01 00 12 00
00 00 00 00 00 00 00 00 00 6f
```

Joined: `00 08 8e 21` + 24 payload bytes + `6f` — and `crc8(8e 21 …)` really is
`6f`. Validating either notification on its own rejects both: the first fails
`byte[0] == 0x00`, the second fails the checksum. Because a rejected reply looks
exactly like "no answer yet", the failure surfaces as a timeout on the block read
while every short reply keeps working.

The split is also not a property of the device: the same firmware answered one
device's block in a single notification and the other's in two, so a client has to
handle both. Reassemble until the marker is `0x00`, cap the burst (a device that
never ends one must not swallow the link), and discard whatever is buffered when a
new command is written.

### Reply classes (byte 2, `type = (byte2 & 0x3C) >> 2`)

| type | name | shape |
|------|------|-------|
| 0 | acknowledgement | no payload; `00 net hdr a_hi crc8` is 5 bytes — the verdict on a write |
| 1 | scalar | 4 payload bytes |
| 2 | text | up to 14 ASCII bytes, NUL/space padded |
| 3 | block | 24 payload bytes |
| 9 | refusal | `u32 code` in the first 4 payload bytes |

Type 0 is the device answering a write. That frame is the only way to tell an
accepted setting from a refused one: the GATT write itself completes either way.

A refusal is the device rejecting the command for that register. Codes observed
on this firmware:

| code | meaning |
|------|---------|
| `0x02` | register is not present on this network |
| `0x0103` | register exists, this selector does not (`C0/0x93` selectors 2…4) |
| `0x0400` | field exists and is read-only (the `0x89` selector block) |

A refusal is **not** an error in the transport. Treat it as an authoritative
"this feature does not exist on this device" and surface it as such, rather than
retrying or retrying-on-another-network.

Observed refusals, so a log line can be recognised without a device at hand:

```
C9/0x93 any selector          -> 00 08 a7 24 02 00 00 00 <crc>   (0x02)
C0/0x93 selector 2, 3 or 4    -> 00 C0 e7 24 03 01 00 00 c4      (0x0103)
C0/0x89 (Find My IQOS)        -> 00 C0 a7 22 02 00 00 00 <crc>   (0x02)
```

## Network byte

The request network byte is echoed back in a device-specific encoding, so the
reply's byte 1 must never be compared against the request's:

| request network | echoed byte |
|-----------------|-------------|
| `0xC0` | `0xC0` |
| `0xC9` | `0x08` |
| `0xD2` | `0x51` |

## Command classes

| op byte | meaning | shape |
|---------|---------|-------|
| `0x00 \| a_lo` | plain read | `00 net op a_hi crc8` |
| `0x04 \| a_lo` | parameterised read | `00 net op a_hi selector 00 00 00 crc8` |
| `0x44 \| a_lo` | write | `00 net op a_hi value… crc8` |

## Register map

Only the registers below answered on this firmware. Everything in `0x89–0x8F`
and `0x91–0xA7` refused with code `0x02` on all three networks.

| register | net | class | contents |
|----------|-----|-------|----------|
| `0x00` | C0 | text | firmware block: `16 00 91 04 03 …` → `145.4.3` |
| `0x0C` | C0 | text | internal serial, ASCII, 14 characters, e.g. `TSN0000FAKE001` |
| `0x83` | C9 | scalar | labelled millivolts, but not a cell voltage — unread, see below |
| `0x84` | C0 | scalar | u16 hundredths °C, e.g. `1518` → 15.18 °C |
| `0x86` | C9 | block | lifetime counters (see below) |
| `0x88` | C9 | text | product code, ASCII, e.g. `42PT` |
| `0x90` | C0 | scalar | LED brightness, `0…100`, observed `3C` → 60 % |
| `0x10` | C0 | scalar | lock flag: `02 FF 00 00` locked, `00 00 00 00` unlocked |

Everything else that answered is unconfirmed: `0x01`, `0x03`, `0x04`, `0x07`,
`0x08`, `0x0B`, `0x10`, `0x11`, `0x17`, `0x80`, `0x81`, `0x82`, `0x85`, `0x87`.
`0x85` returns a 24-byte block whose layout is a near-miss for the counter block:
its first u16 does equal the lifetime sticks, but offsets 6 and 10 do not hold the
heating time or the puff count. Reading counters out of `0x85` yields one correct
number followed by two wrong ones, which is worse than an outright failure.

`0x90` is the LED brightness, not the battery level: it accepts `00…64` and
clamps above 100 (writing `FF` stored `64`), and the two presets the app offers are
exactly its endpoints. Battery level comes from GATT only — the characteristic
read `96 %` while this register held 60.

`0x83` looks like millivolts and is not. `C9/0x83` answered `FE 00 C8 00` and
`D2/0x83` answered `58 09`, neither of which is a 3.7–4.2 V cell voltage, and both
non-zero, so it is not an empty register either. **The app does not read it**: a
register that costs a full timeout inside the few awake seconds is not worth a
number nothing displays, and battery level comes from the GATT characteristic.
`IQOSProtocolParser.temperature` and `counters` are the two scalar/block decoders
that stay.

### Register `0x86` — lifetime counters

24-byte block, little endian, offsets into the payload:

| offset | width | field |
|--------|-------|-------|
| 0 | u32 | lifetime sticks |
| 4 | u16 | lifetime sticks, mirrored |
| 6 | u32 | accumulated heating time in **quarter** seconds |
| 10 | u32 | lifetime puffs |

Observed: `a3 17 00 00` → 6051 sticks, `cc 39 3c 00` → 3 946 956 quarter
seconds → 986 739 s, `8f 3d 01 00` → 81 295 puffs (13.43 puffs/stick).

Two traps:

- **These are 32-bit.** Puffs above 65535 are normal; a 16-bit read truncates
  81295 to 15759 and looks like a plausible count.
- The counters are **lifetime totals only**. There is no per-day history on the
  device. Daily usage has to be derived by logging the totals over time and
  differencing them.
- **The block is longer than one notification.** At the default MTU the `0x86` reply
  arrives in two pieces, and a client that parses notifications instead of
  reassembling them reports every counters read as a timeout.

## Settings: write, then read back

A `withResponse` write completes as soon as the GATT layer hands the frame over.
It says nothing about whether the device accepted the setting, and the app has no
way to know from that alone. Two checks are needed, and both were missing:

1. **Read the verdict.** An accepted write answers with a type 0 frame on the same
   register; a refused one answers with type 9 and a code. Silence means the
   device accepted it without comment.
2. **Read the value back.** The verdict only says the register accepted the write.

### Registers that actually answer on ILUMA i ONE

One-piece models answer on network `0xC0` where a holder-based model answers on
`0xC9`. Every row below was written, read back and restored on hardware.

| setting | register | read | write |
|---------|----------|------|-------|
| Brightness | C0/`0x90` | `00 C0 00 24 FC` | `00 C0 44 24 64 00 00 00 34` (100 %) |
|  |  |  | `00 C0 44 24 1E 00 00 00 9A` (30 %) |
| Auto Start | C0/`0x93` sel 1 | `00 C0 07 24 01 00 00 00 22` | `00 C0 47 24 01 <v> 00 00 <crc>` |
| FlexPuff | D2/`0x89` sel 3 | `00 D2 05 22 03 00 00 00 17` | `00 D2 45 22 03 <v> 00 00 <crc>` |
| Lock / unlock | C0/`0x10` | `00 C0 00 04 1C` | `00 C0 44 04 02 FF 00 00 5A` / `00 C0 44 04 00 00 00 00 5D` |

Auto Start reads back as `01 <v> 00 00`; FlexPuff as `03 <v> 00 00`, mirrored on
`C9/0x89`, which is readable but only writable through `D2`.

The `0x89` selector block holds five fields on both `C9` and `D2`. Selector 3 is
FlexPuff and selector 5 is writable; selectors 2 and 4 answer `0x0400` (read-only)
and read `01`. Selector 1 accepts writes but does not survive a disconnect — it
reads back `00` on the next connection regardless of what was written, so it is a
transient flag, not a setting, and the app does not touch it.

Locking differs from the crate's three-command sequence: the flag commits when the
register is **read back**, so write + read is the operation. The crate's third
command (`C0/0x01`) answers type 2 on this device and is not needed.

Brightness is written on the same network it is read from. The crate's brightness
sequence writes the level to `C9/0x90` first and `C0/0x90`… `C9/0x90` is refused
here, so a copy of that sequence only ever reaches half the device.

### Availability on this firmware

Verified on `ILUMA i ONE` / v145.4.3 by writing, reading back and restoring:

| setting | result |
|---------|--------|
| Brightness C0/`0x90` | works, `0…100`, clamps at 100 |
| Auto Start C0/`0x93` sel 1 | works |
| FlexPuff D2/`0x89` sel 3 | works — despite the crate's model table marking it unsupported for this model |
| Lock C0/`0x10` | works |
| Smart Gesture `0xC9/0x93` sel 4 | refused `0x02`; `C0/0x93` sel 4 refused `0x0103` |
| Pause Mode `C0/0x93` sel 2 | refused `0x0103` |
| FlexBattery `0xC9/0x94` | refused `0x02` |
| Vibration `0xC9/0x8C`, `0xC9/0x13` | refused `0x02` |
| Find My IQOS C0/`0x89` | refused `0x02` |
| Telemetry `C9/0x02`, `0xC0/0x02` | refused `0x02`; use the `0x86` counters instead |

Capability gating cannot live in one static table keyed on the model name, and it
cannot be copied from the crate either: this device supports FlexPuff, which the
crate marks unsupported, and refuses brightness and Smart Gesture, which it marks
supported. The authoritative answer is the reply the device sends.

## Pitfalls in the `iqos` crate v1.1.1

Six of its 33 frame constants carry checksums that do not match CRC-8 over the
rest of the frame. Copying them verbatim produces commands the device silently
drops.

| constant | in the crate | correct |
|----------|--------------|---------|
| `SMARTGESTURE_ENABLE_COMMAND` | `…04 01 00 00 3C` | `…71` |
| `SMARTGESTURE_DISABLE_COMMAND` | `…04 00 00 00 57` | `…1A` |
| `FLEXPUFF_DISABLE_COMMAND` | `…03 00 00 00 0A` | `…61` |
| `CONFIRMATION_COMMAND` | `00 C0 01 00 F6` | `00 C0 01 00 15` |
| `LOAD_TELEMETRY_COMMAND` | `…01 01 75 D6` | `…2C` (constant unused here) |
| `LOAD_TIMESTAMP_COMMAND` | `…00 04 38 EF` | `…E2` (constant unused here) |

The FlexPuff one is the clearest tell: the disable constant is byte-identical to
the enable constant, including the payload byte it is supposed to change.

Build frames by computing CRC-8, never by pasting constants.

A second, quieter trap: the crate addresses the settings block on `0xC9` without
asking the model. On a one-piece device that network refuses every one of those
registers (`0x02`), so a faithful port of its sequences looks correct, sends valid
frames, and changes nothing. `iqos autostart`, `iqos brightness` and `iqos
vibration` all fail against this device for exactly that reason. The same byte
sequences on `0xC0` work.

## Transport rules

- **One outstanding request at a time.** The SCP channel has no correlation id
  beyond the echoed register; concurrent requests will steal each other's replies.
- **Match replies by register**, not by arrival order. The channel also carries
  unsolicited status frames; a reply only completes a request when its echoed
  register matches the outstanding one. Drop anything else without disturbing the
  pending request.
- **A refusal is a valid reply.** Complete the request with it and let the parser
  turn it into an `.unsupported` error naming the register.
- **Never trust a write.** Read back (see above).
- The counters block is 24 payload bytes; allow a longer timeout than scalars.
- **A notification is a fragment, not a frame.** Reassemble until the marker byte is
  `0x00` before parsing; see *Fragmented replies* above. The block read is the one
  that needs it.
- **A wait belongs to one attempt.** A cancelled timeout still runs - `Task.sleep`
  throws at once, and a body that then looks at "the current request" fails the
  request after it. Every read, write and reply slot carries the id of the attempt
  that installed it, and a timer or a late failure may only end that one. Without
  this, a write that failed late closed the reply of the command that had already
  replaced it, and the frame the device did send arrived with nothing to hand it to.

## Scope

This document covers reading state and the handful of settings IQ Tool exposes.
It intentionally does not cover firmware updates, factory reset, or anything that
affects heating or charging behaviour beyond the settings above.
