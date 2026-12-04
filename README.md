# IQ Tool

English | [繁體中文](README.zh-Hant.md)

<div align="center">

[![Swift](https://img.shields.io/badge/Swift-5-orange?style=for-the-badge&logo=swift&logoColor=white)](https://www.swift.org/)
[![Platform](https://img.shields.io/badge/Platform-iOS-black?style=for-the-badge&logo=apple&logoColor=white)](https://developer.apple.com/ios/)
[![Bluetooth](https://img.shields.io/badge/Bluetooth-CoreBluetooth-0082FC?style=for-the-badge&logo=bluetooth&logoColor=white)](https://developer.apple.com/documentation/corebluetooth)
[![SideStore](https://img.shields.io/badge/SideStore-Source-7B2CBF?style=for-the-badge&logo=ios&logoColor=white)](https://raw.githubusercontent.com/jonas7414/iqos_tool_ios_app/main/apps.json)

</div>

IQ Tool is an iOS utility for educational and research use. It connects to supported IQOS-family devices over Bluetooth, shows device information, tracks usage history, and exposes supported device controls.

This app is inspired by and derived from the device-control research in [`hauntedfail/iqos_cli`](https://github.com/hauntedfail/iqos_cli). The iOS app reimplements the workflow with a touch-first interface.

> This project is not affiliated with, endorsed by, or sponsored by Philip Morris International. IQOS and related marks belong to Philip Morris International and their respective owners.

## Features

- Scan nearby devices and connect to known devices, several at once, each with a name you choose.
- See each device's own lifetime totals — sticks, puffs and heating hours since it was made — in the device detail and in the statistics.
- View device name, model, connection status, battery level, signal strength, serial number, firmware, product number and temperature.
- Read firmware version, product number, total usage count, days used, voltage, and diagnostics.
- Track usage as a per-device ledger: sticks, puffs, heating time and cost per hour, day, week and year.
- Switch the statistics page between aggregations and between sticks, puffs, heating time and money, with a heat map, bars, trend, average puffs per stick and daily heating average.
- Build a report for a week, a month or a year and export it as one shareable image, at phone width and in the current light or dark appearance: one big number, one verdict, a day strip, what it cost, and the health lock rule when it is on.
- Read the chart by touching it: a tooltip follows the finger and the numbers stay below after you let go, split by device when several are selected.
- Drill into a read log that lists every observation with the actual time the app made it.
- Automatically search for known devices when the app opens, then refresh data after connecting.
- Configure data refresh interval, background refresh, background scan, and auto search.
- Set a health lock: after a new stick is detected, the device stays locked for as long as a lock period is set.
- Read every known device on a timer while the app is open, and the saved log keeps the history of what happened across launches.
- Export the recorded usage, paired devices and settings to one JSON file, and import it on another phone — merged into what is there, or replacing it.
- Supported device controls:
  - Indicator light brightness
  - Battery mode: Performance / Eco
  - Pause mode
  - FlexPuff
  - Auto Start
  - Smart Gesture
  - Vibration settings
  - Lock / unlock
  - Find device
- Switch between light, dark, or system appearance.
- Turn debug logging on or off, and export the diagnostics as one text file.
- Built-in English and Traditional Chinese interface.

## Installation

### SideStore Source

Add this source URL in SideStore:

```text
https://raw.githubusercontent.com/jonas7414/iqos_tool_ios_app/main/apps.json
```

The current release points to:

```text
https://github.com/jonas7414/iqos_tool_ios_app/releases/download/v1.0.4/iqos_tool-v1.0.4.ipa
```

SideStore will download the unsigned IPA and sign it with your configured Apple ID.

### Manual IPA Install

1. Open the GitHub release page.
2. Download the `.ipa` asset.
3. Open SideStore.
4. Import the downloaded IPA.

## Compatibility Notes

Feature support depends on the connected device model and firmware. Some controls are only available on newer ILUMA i-family devices.

| Feature                        | Availability                |
| ------------------------------ | --------------------------- |
| Battery and status             | Supported devices           |
| Diagnostics and usage counters | Supported devices           |
| Indicator light brightness     | Supported devices           |
| Find device                    | Supported devices           |
| Lock / unlock                  | Supported devices           |
| FlexPuff                       | Selected models             |
| Battery mode                   | Selected models             |
| Auto Start                     | Selected models             |
| Smart Gesture                  | Selected models             |
| Widgets                        | Not shipped in this release |

## Widget Status

The widget extension is still in the project but is no longer built into the app. Sideloaded builds are re-signed with a provisioning profile that does not carry the App Group, so the app and the extension cannot share the snapshot file and the widget showed zeros. Re-enabling it needs a profile with `group.iqos-tool.iqos-tool`.

## Background Behaviour

iOS decides whether a background refresh or a suspended Bluetooth connection ever runs; the app asks and handles whatever it is given. A setting written while the device cannot be reached is queued and applied the next time the app connects, and reads that fail stay at their last known value instead of becoming zero.

## Support Matrix

| Version | Minimum iOS | Build SDK | Status |
| ------- | ----------- | --------- | ------ |
| v2.2.0  | iOS 26.4    | iOS 26.4  | Supported |
| v2.1.0  | iOS 26.4    | iOS 26.4  | Supported |
| v2.0.0  | iOS 26.4    | iOS 26.4  | Supported |
| v1.0.4  | iOS 26.4    | iOS 26.4  | Supported |

## Known Issues

1. The displayed days-used count may be incorrect. A future release will revisit the diagnostics parsing and display logic.
2. The health lock can only unlock the device while the app can reach it. The scheduled notification is what gets the app opened in time, so deny notification permission and the lock will wait for your next connection instead.
3. A new stick is detected from the device's lifetime counters, so consumption that happens while another app or a computer holds the connection is attributed to the first read afterwards.
4. Reading in the background is bounded by iOS. The app asks for two things: a pending connection per device (with the `bluetooth-central` background mode, iOS wakes the app when the device becomes reachable — that is when it gets read) and an opportunistic `BGAppRefreshTask`. Neither is a timer, both are cancelled if the app is force-quit from the app switcher, and only the foreground reads on a schedule.

## Requirements

- iPhone with Bluetooth enabled
- SideStore for sideload installation, or Xcode for local development
- A supported nearby device
- iOS 26.4 or later

The app uses these system capabilities:

- Bluetooth access
- Background Bluetooth mode

## Development

The full guide — prerequisites, every build command, version bumping, artifact packaging and
troubleshooting — is in [BUILD.md](BUILD.md). The short version:

Open the project:

```bash
open iqos_tool.xcodeproj
```

Build for simulator:

```bash
xcodebuild build-for-testing \
  -project iqos_tool.xcodeproj \
  -scheme iqos_tool \
  -destination 'generic/platform=iOS Simulator'
```

Build an unsigned iPhoneOS app for IPA packaging:

```bash
xcodebuild \
  -project iqos_tool.xcodeproj \
  -scheme iqos_tool \
  -configuration Release \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

## Project Structure

```text
.
├── apps.json
├── iqos_tool.xcodeproj
├── Shared/              # ledger totals, money formatting, widget snapshot
├── iqos_tool/
│   ├── App/             # compliance gate, root navigation
│   ├── Design/          # Liquid Glass design system
│   ├── Domain/          # ledger, queries, totals, store
│   ├── Features/        # devices, stats, report, settings
│   ├── IQOSClient/      # protocol, transport, CoreBluetooth client
│   ├── Services/        # device manager, stores, notifications, background
│   ├── en.lproj/
│   ├── zh-Hans.lproj/
│   └── zh-Hant.lproj/
├── iqos_tool_widget/
├── iqos_toolTests/
└── iqos_toolUITests/
```

## Upstream Credit

This project originates from research and protocol behavior in:

- [`hauntedfail/iqos_cli`](https://github.com/hauntedfail/iqos_cli)
- [`hauntedfail/iqos`](https://github.com/hauntedfail/iqos)

## Legal and Safety Notice

IQ Tool is provided for educational and research purposes only.

The app includes a first-run compliance gate. It is not intended for use where prohibited by local law. Users are responsible for following applicable laws and device terms in their region.

All actual rights related to IQOS, device names, trademarks, and related intellectual property belong to Philip Morris International and their respective owners.

## License

Review the upstream licenses before distributing binaries or modified versions. This repository references behavior from GPL-licensed upstream projects, so redistribution may have license obligations.
