# IQ Tool

English | [简体中文](README.zh-Hans.md) | [繁體中文](README.zh-Hant.md)

[![iOS 26.4+](https://img.shields.io/badge/iOS-26.4%2B-black?logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Latest release](https://img.shields.io/github/v/release/MartialBE/iqos_tool)](https://github.com/MartialBE/iqos_tool/releases)
[![SideStore source](https://img.shields.io/badge/SideStore-source-7B2CBF)](https://raw.githubusercontent.com/MartialBE/iqos_tool/main/apps.json)

IQ Tool is an iOS app for IQOS ILUMA devices. It connects over Bluetooth Low Energy, reads what the
firmware answers with — model, serial number, firmware, battery, lifetime counters, lock state —
and turns those counters into a per-device usage ledger: sticks, puffs, heating time and money,
with statistics, a shareable report card and an optional health lock. It is built for educational
and research use.

> **This is a fork.** Upstream is
> [`jonas7414/iqos_tool_ios_app`](https://github.com/jonas7414/iqos_tool_ios_app); this fork is
> maintained at [`MartialBE/iqos_tool`](https://github.com/MartialBE/iqos_tool). The fork reworks
> the interface, the usage ledger, the background read path and the Bluetooth client. Releases and
> the SideStore source are published from here, so file fork-specific bugs here rather than
> upstream.

> Not affiliated with, endorsed by, or sponsored by Philip Morris International. IQOS and related
> marks belong to Philip Morris International and their respective owners.

## Screenshots

<table>
  <tr>
    <td><img src="docs/screenshots/en/devices.png" width="330" alt="Device list"></td>
    <td><img src="docs/screenshots/en/device.png" width="330" alt="Device detail"></td>
  </tr>
  <tr>
    <td>Paired devices: battery, usage today, and a health lock that is running.</td>
    <td>Device detail: what was read, the settings, the lock and the lifetime counters.</td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/en/stats.png" width="330" alt="Statistics"></td>
    <td><img src="docs/screenshots/en/report.png" width="330" alt="Report"></td>
  </tr>
  <tr>
    <td>One month across three devices: totals, a bar per day, the comparison, early releases.</td>
    <td>The report card, rendered as one image for the share sheet.</td>
  </tr>
</table>

## Features

### Devices

- Scan, pair and rename several devices at once.
- A card per device with battery, model, serial number, reachability and usage today.
- Lifetime counters read from the device, shown apart from the growth the app has observed since
  pairing.
- A device out of range is reported as out of range; values stay at the last read and reconnection
  backs off instead of retrying on every advertisement.

### Usage ledger

The firmware reports lifetime totals only and keeps no per-day history, so the ledger is built by
differencing:

- Every successful read becomes an observation with its real timestamp, listed newest first in
  **Read log**.
- Growth is folded into the hour it was observed in, then summed into day, week, month and year.
- Sticks, puffs and heating seconds are always recorded. Money starts once a pack price is set;
  earlier days are re-priced on request.
- A counter that goes backwards means the device was reset, so the baseline is rebased rather than
  recording a negative day.

### Statistics

- Day, week, month, year, a custom range, or all time — read as sticks, puffs, heating time or
  money, with the comparison against the previous period.
- Stacked bar chart, one colour per device, with a touch tooltip and the touched day left in a strip
  underneath.
- Heatmap of hours and weekdays, plus a rhythm card: streak, busiest day, first and last stick,
  puffs per stick, and how often a health lock was released early.
- A device picker to scope everything to one device or all of them.

### Report

- Week, month or year, rendered as one image at phone width: the headline number, the verdict
  against the previous period, a day strip, the cost, the per-device split and the health-lock
  rule.
- Drawn in the current light or dark appearance and shared through the system share sheet.

### Health lock

- Optional. When a read observes a new stick, the app locks the device and unlocks it once the
  window you set has passed.
- While a lock is running, the Lock Screen and the Dynamic Island show a live activity covering
  every lock the app holds, and a notification fires when the device can be picked up again.
- Lock length is capped, a lock can be released by hand, and one whose window already closed is
  never applied afterwards. Early releases are logged and counted in the statistics.

### Background reads

- iOS decides when a background refresh happens. The app registers a pending connection per device,
  so `bluetooth-central` wakes it when a device becomes reachable — the only moment its counters can
  be read — with one opportunistic `BGAppRefreshTask` as a fallback. Background refresh can be
  switched off per device.
- Neither is a timer, and both are dropped if the app is force-quit from the app switcher. Only the
  foreground interval runs on a clock.
- An IQOS turns its radio off until it is picked up or its button is pressed. In the foreground the
  app scans for known devices, connects as soon as one advertises, and releases the link
  afterwards.

### Settings

Only the controls the connected model answers for are shown. On ILUMA i ONE:

| Control | Effect |
| --- | --- |
| Indicator light | Brightness of the status light, 0–100 % in 5 % steps |
| Auto Start | Starts heating when a stick is inserted |
| FlexPuff | Extra puffs from FlexPuff sticks |
| Device lock | Keeps the heater locked until it is unlocked again |

Every write is verified rather than assumed: the app reads the type-0 verdict, then reads the value
back, and reports a rejection instead of showing a switch that moved. A write made while the device
cannot be reached is queued and applied on the next connection.

### Backup and logs

- The ledger, paired devices and settings export to one JSON file and import on another phone,
  either merged or replacing.
- Debug logging can be turned on and the diagnostics exported as a text file. Entries survive
  relaunches, so a "it never connects" report can be answered the next morning.

## Compatibility

| | ILUMA i ONE | Other ILUMA i | ILUMA / ILUMA PRIME |
| --- | --- | --- | --- |
| Battery, status, diagnostics, lifetime counters | Yes | Yes | Yes |
| Indicator light brightness | Yes | Yes | Yes |
| Device lock | Yes | Yes | Yes |
| Auto Start | Yes | Yes | — |
| FlexPuff | Yes | Yes | — |

**ILUMA i ONE is the only model tested on hardware**; every other row is the same protocol, read
and written best-effort. "Yes" means the register answered on a real device. Smart Gesture, Pause
Mode, FlexBattery, the vibration block and Find My IQOS are decoded by the client but not exposed as
controls, because ILUMA i ONE rejects them (`C9/0x93`, `C9/0x8C`, `C9/0x94`, `C9/0x13`, `C0/0x89`
answer with rejection 2 or 259). See [`PROTOCOL.md`](PROTOCOL.md) for the register map, refusal codes
and reply framing.

There is no Android or web client; the app is iPhone-only.

## Requirements

- An iPhone with Bluetooth on, running **iOS 26.4 or later**
- A supported IQOS device nearby
- [SideStore](https://sidestore.io) or AltStore for a sideloaded install, or Xcode with an iOS SDK
  ≥ 26.4 to build it yourself

The app requests Bluetooth access, the background Bluetooth mode, notification permission (for the
health lock) and Live Activities.

## Install

### SideStore source

```text
https://raw.githubusercontent.com/MartialBE/iqos_tool/main/apps.json
```

Add the URL as a source. SideStore downloads the unsigned IPA and signs it with your own Apple ID.
Current release: **v2.5.6 (build 33)**.

### From a release

1. Open the [releases page](https://github.com/MartialBE/iqos_tool/releases).
2. Download the `.ipa` asset.
3. Import it in SideStore or AltStore and let it sign.

### Jailbroken

`./packaging/build_local.sh` also produces a `.ipk` for Sileo or Zebra — rootless into `/var/jb/`
by default, rootful with `IPK_ROOTFUL=1`. CI publishes the `.ipa` only.

### From source

The full guide is in [`BUILD.md`](BUILD.md). The short version:

```bash
git clone https://github.com/MartialBE/iqos_tool.git
cd iqos_tool
open iqos_tool.xcodeproj

# compile check against the simulator SDK
xcodebuild build-for-testing -project iqos_tool.xcodeproj -scheme iqos_tool \
  -destination 'generic/platform=iOS Simulator'

# unsigned device build, the same one CI packages into the IPA
xcodebuild -project iqos_tool.xcodeproj -scheme iqos_tool -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```

## Known limitations

1. **One model is verified.** ILUMA i ONE has been read, locked, unlocked and written to on
   hardware. Everything else is best-effort.
2. **The widget renders zeros.** The extension ships with the app and reads a snapshot file that
   nothing writes yet. The health-lock live activity is separate and does work.
3. **Sideloaded builds have no App Group.** SideStore re-signs the app with a profile that does not
   carry `group.iqos-tool.iqos-tool`, so every store falls back to the app's own defaults. Data
   persists, but it cannot be shared with the widget. The app logs this once.
4. **Usage by another app is attributed to the next read.** The device keeps no per-stick times, so
   sticks consumed while a different app or a computer held the link land on the next observation.
5. **Background reading is bounded by iOS.** Pending connections and `BGAppRefreshTask` are chances,
   not guarantees, and neither survives a force-quit.
6. **The health lock needs notifications to be punctual.** A lock only unlocks while the app can
   reach the device; the scheduled notification is what gets the app opened in time. Deny
   notification permission and the lock waits for your next connection.
7. **"Days used" from the firmware is not trusted.** Reporting for that field is inconsistent, so
   the statistics screen derives everything from counters.

## Development

- Six layers, one direction: transport → codec → device actor → services → domain → SwiftUI. The UI
  never touches `CoreBluetooth`, and `Domain/` never reaches for a singleton.
- No third-party dependencies: Foundation, CoreBluetooth, WidgetKit and SwiftUI only.
- XCTest only. The unit suite rides the app scheme and needs an installed iOS ≥ 26.4 simulator:

  ```bash
  xcodebuild test -project iqos_tool.xcodeproj -scheme iqos_tool \
    -destination 'platform=iOS Simulator,name=iPhone 17' \
    -only-testing:iqos_toolTests
  ```

- [`BUILD.md`](BUILD.md) covers packaging, version bumping and troubleshooting.
  [`PROTOCOL.md`](PROTOCOL.md) is the reverse-engineered BLE reference; update it with any change
  under `IQOSClient/`.

```text
.
├── iqos_tool/
│   ├── App/             # compliance gate, tab shell
│   ├── IQOSClient/      # transport, frame codec, register map, models
│   ├── Domain/          # ledger, queries, periods, retry schedule, backup
│   ├── Services/        # device manager, stores, health lock, background refresh
│   ├── Features/        # devices, stats, report, settings
│   ├── Design/          # card chrome and tokens
│   └── {en,zh-Hans,zh-Hant}.lproj/
├── Shared/              # totals and money formatting, shared with the widget
├── iqos_tool_widget/    # usage widget and the health-lock live activity
├── iqos_toolTests/      # unit suite
├── iqos_toolUITests/
└── packaging/           # .ipa / .ipk producer
```

## Credits

- [`jonas7414/iqos_tool_ios_app`](https://github.com/jonas7414/iqos_tool_ios_app) — the upstream
  iOS app this repository forks
- [`hauntedfail/iqos_cli`](https://github.com/hauntedfail/iqos_cli) — the original device-control
  research the protocol work follows
- [`hauntedfail/iqos`](https://github.com/hauntedfail/iqos)

## Disclaimer

IQ Tool is provided for educational and research purposes only. It ships a first-run compliance
gate and is not intended for use where local law prohibits it; you are responsible for the laws and
device terms that apply in your region. All IQOS names, device names, trademarks and related
intellectual property belong to Philip Morris International and their respective owners.

## License

Neither this repository nor the upstream repository ships a license file, so no license is granted
by default and all rights stay with the respective authors. Behaviour documented here was derived
from the GPL-licensed upstream projects above, which may carry obligations on redistribution. If you
want to distribute a modified build, raise it with upstream first.
