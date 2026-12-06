# Repository Guidelines

SwiftUI iOS app (`IQ Tool`) that drives IQOS-family devices over CoreBluetooth and derives a usage
ledger from their lifetime counters. Single Xcode project, four targets, **no third-party
dependencies** (no SPM, no CocoaPods, no binary frameworks) — Foundation, CoreBluetooth, WidgetKit,
SwiftUI only.

## Project Overview

- Purpose: connect to IQOS devices, read device info (model, battery, firmware, serial, product
  number, temperature, counters), expose the firmware settings the device actually accepts, and
  track sticks/puffs/heating time per device as a ledger with stats and a shareable report.
- Positioning is load-bearing: educational/research use, **not affiliated with Philip Morris
  International**, and derived from `hauntedfail/iqos_cli`. Any README/`apps.json` edit must keep the
  independence blockquote, the educational framing, and both upstream credit links.
- Everything lands on `main`. There is no branch workflow, no PR template, no release automation
  beyond one tag-triggered workflow that only builds an unsigned `.ipa`.

## Architecture & Data Flow

Six layers, strictly one-directional. Lower layers never import SwiftUI; the UI never touches
`CoreBluetooth`.

| Layer | Types | Path |
|---|---|---|
| Wire | `IQOSTransport` protocol; `CoreBluetoothIQOSTransport` (only GATT code) | `iqos_tool/IQOSClient/IQOSTransport.swift`, `.../CoreBluetoothIQOSClient.swift` |
| Codec | `IQOSProtocol`, `IQOSFrame`, `IQOSProtocolParser`, `Register` — pure, no I/O | `iqos_tool/IQOSClient/IQOSProtocol.swift` |
| Device | `actor IQOSDevice` — capability gating, per-device request serialisation, read-back verification | `iqos_tool/IQOSClient/IQOSTransport.swift` |
| Services | `@MainActor final class DeviceManager: ObservableObject` (the only singleton) + six non-observable `*Store` classes | `iqos_tool/Services/` |
| Domain | `UsageLedger`, `DeviceLedger`, `DayRecord`, `UsageQuery`, `StatsPeriod`/`StatsRange`, `Backup` — `Sendable` value types + `static` functions | `iqos_tool/Domain/`, `Shared/` |
| UI | `Features/*` SwiftUI screens, tokens in `Design/DesignSystem.swift` | `iqos_tool/Features/` |

Read path, in order — this is the shape any new feature follows:

1. `CBPeripheralDelegate.didUpdateValue` → `CoreBluetoothIQOSTransport.handleNotification(_:)`.
2. `IQOSFrame(raw:)` validates length, leading `0x00`, and CRC-8; derives `register` and reply `type`.
3. The frame resumes the `CheckedContinuation<IQOSFrame?, Error>` stashed in `pendingReply`, matched
   **by register**, never by arrival order. Non-matching frames are logged and dropped.
4. `IQOSDevice.readDiagnosis()` → `IQOSProtocolParser.counters(from:)` decodes the 24-byte block
   (u32 sticks @0, u32 quarter-seconds @6, u32 puffs @10).
5. `DeviceManager.performRefresh(_:)` → `recordCounters(_:for:)` →
   `UsageLedger.record(counters:id:name:model:serialNumber:pricePerStick:date:calendar:)`, which diffs
   against the previous `LifetimeCounters` (`UsageTotals.growth(since:)`) and folds the delta into
   `DayRecord`.
6. `UsageStore.save(_:)` writes the ledger; `@Published private(set) var ledger` fires.
7. Views derive everything through `DeviceManager` wrappers over `UsageQuery`
   (e.g. `manager.totals(in:deviceIDs:)`), which take the ledger and calendar as parameters.

Two protocol invariants govern all client work, both documented in `PROTOCOL.md`:

- **A GATT write ACK proves delivery only.** Every setter must read the type-0 verdict *and* read the
  value back, then throw on mismatch. `IQOSDevice.setBrightness`, `setFlexPuffEnabled`, and
  `lock()`/`unlock()` are the reference implementations. Writes treat silence as acceptance; reads
  treat silence as `IQOSError.timeout`.
- **Counters are polled, not pushed.** The device reports lifetime totals only; per-day usage exists
  solely because the app differences successive reads. There is no device-side history to fetch.

## Key Directories

| Path | Contents |
|---|---|
| `iqos_tool/IQOSClient/` | BLE transport, frame codec, register map, `IQOSError`, `Models.swift` (12 model types), ad throttling |
| `iqos_tool/Domain/` | Ledger and query math, period/range, `RetrySchedule`, backup import/export, file persistence |
| `iqos_tool/Services/` | `DeviceManager`, settings, known devices, log, health lock, pending actions, background refresh, shared defaults |
| `iqos_tool/Features/` | One folder per screen: `Devices/`, `Stats/`, `Report/`, `Settings/` |
| `iqos_tool/App/` | `AppShell` → compliance gate → `RootView` tab shell (`AppTab`: devices, statistics, report, settings) |
| `iqos_tool/Design/` | `GlassCard`, `SectionHeading`, `MetricTile`, `StatusPill`, `Color.seriesColor(_:)` — the only place card chrome is defined |
| `Shared/` | `UsageTotals`, `MoneyFormat`. Compiled into **both** the app and the widget: extension-safe APIs only |
| `iqos_toolTests/` | XCTest unit suite (13 files, 87 test methods) |
| `iqos_tool_widget/` | WidgetKit extension + `WidgetBridge`. **Embedded in the app**: the app target owns the `Embed Foundation Extensions` phase and the target dependency. Nothing writes its snapshot, so it renders placeholder zeros (see Traps) |
| `packaging/` | `build_local.sh` — `.ipa` + `.ipk` producer |
| `dist/`, `test/` | Gitignored build artifacts and manual diagnostic/screenshot drops. Never commit, never delete. `.gitignore` also covers `skills-lock.json`, `.agents/`, `.claude/` — agent scratch dirs, not source |

## Development Commands

Requires Xcode with an iOS SDK ≥ 26.4 (`IPHONEOS_DEPLOYMENT_TARGET = 26.4`). No linter, formatter, or
fastlane is configured — the compiler plus `LocalizationFormatTests` are the whole static gate.

```bash
# Compile check (fastest; no signing, no simulator runtime needed)
xcodebuild -project iqos_tool.xcodeproj -scheme iqos_tool \
  -destination 'generic/platform=iOS Simulator' build-for-testing

# Unit tests — needs an installed iOS >= 26.4 simulator runtime.
# There is no iqos_toolTests scheme; tests ride the app scheme.
xcodebuild test -project iqos_tool.xcodeproj -scheme iqos_tool \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:iqos_toolTests

# Single test class or method
xcodebuild test -project iqos_tool.xcodeproj -scheme iqos_tool \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -only-testing:iqos_toolTests/UsageLedgerTests

# Device build, unsigned (what CI runs; also catches wholemodule-only errors)
xcodebuild -project iqos_tool.xcodeproj -scheme iqos_tool \
  -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/DerivedData" CODE_SIGNING_ALLOWED=NO build

# Release artifacts into dist/ (version comes from Info.plist, not this script)
./packaging/build_local.sh                 # rootless -> /var/jb/
IPK_ROOTFUL=1 ./packaging/build_local.sh   # rootful  -> /
```

Available schemes: `iqos_tool`, `iqos_tool_widget`. There is no `xcshareddata/xcschemes` — both are
auto-generated by Xcode, so do not rename targets casually.

## Code Conventions & Common Patterns

**Isolation & concurrency.** The app and widget targets set `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`
under `SWIFT_VERSION = 5.0`, so app code is main-actor isolated *without* annotations. Do not sprinkle
`@MainActor`; do add `nonisolated` for work that must run off-main. `SWIFT_STRICT_CONCURRENCY` is
unset — a green build does not prove absence of data races. One actor exists (`IQOSDevice`); no
`DispatchQueue` anywhere. CoreBluetooth callbacks hop with `Task { @MainActor [weak self] in … }`;
timeouts are `Task.sleep` in a detached task, never timers.

**State.** One `ObservableObject` (`DeviceManager`, `@MainActor`, `@Published private(set)`, singleton
because `BGTaskScheduler` registration in `init()` must precede the first frame). Views get it via
`@EnvironmentObject` — including re-injection inside `navigationDestination` and `.sheet` closures,
which SwiftUI does not do for you. No `@Observable`, no `@ObservedObject`. View-local state is `@State`;
everything else is a `private var` computed from `manager`. Dependencies are injected as default
arguments (`init(defaults: UserDefaults? = nil)`, `calendar: Calendar = .current`, `now: Date = Date()`)
— that is the test seam, not a DI container.

**Persistence.** App Group `group.iqos-tool.iqos-tool` (the literal is repeated in 8 Swift files and
both `.entitlements`; there is no shared constant). Ledger is a file, `usage-ledger.json` in the group
container with a `usage.ledger.v2` defaults mirror; the rest are `UserDefaults` keys with explicit
schema suffixes: `app.settings.v2`, `devices.known.v1`, `log.entries.v1`, `actions.pending.v1`,
`health.lock.v1`. Exception: `compliance.status` lives in `.standard` on purpose. Keys are versioned —
bump the suffix and write a hand-rolled `init(from:)` with `decodeIfPresent ?? default` rather than
migrating in place. Store anything cross-process as ISO-8601 JSON.

**Error handling.** `async throws` throughout; no `Result` in app or domain code. `IQOSError` has nine
cases (`bluetoothUnavailable`, `deviceNotFound`, `disconnected`, `characteristicNotFound`,
`unsupported(String)`, `protocolDecode(String)`, `protocolEncode(String)`, `timeout`, `transport(String)`).
A device refusal is `.unsupported` and must not be retried. Best-effort reads use `try?`. Errors reach
the UI as strings (`DeviceStatus.lastError`, via `DeviceManager.describe(_:)`) and as log entries
(`DeviceManager.log(_:_:deviceID:)`, kinds `info|success|warning|failure`, `error`/`warning`/`failure`
are always kept, ring capped at 600). Two independent retry dials live in `RetrySchedule`: read delay
60→300 s, reconnect cooldown 15→300 s.

**Localization.** Three `.strings` catalogs — `iqos_tool/{en,zh-Hans,zh-Hant}.lproj/Localizable.strings`,
483 keys each and kept in exact parity. The widget has `en` + `zh-Hant` only. There are **no
`.xcstrings`** despite `LOCALIZATION_PREFERS_STRING_CATALOGS = YES`; edit the `.strings` files.
Use `LocalizedStringKey` implicitly for `Text`/`Label`/`Button` literals and `String(localized:)` when
a `String` is required. Localize the whole `String(format:)` template, never its fragments:
`String(format: String(localized: "%.1f h"), hours)`. Adding a key means adding it to **all three**
files or `LocalizationFormatTests` fails.

**Naming & structure.**
- `final class` for services; `enum` (no cases) as a namespace for pure function collections;
  `struct` + `Codable, Equatable, Sendable` for every domain value, in that conformance order.
- File-per-type, except tightly-coupled families (`Models.swift`, `UsageLedger.swift`, `HealthLock.swift`,
  `PendingActions.swift`).
- Split views by card, one file per card once it is substantial (`StatsView` → `StatsHeaderView`,
  `StatsChartCard`, `StatsHeatmapCard`, `StatsDevicePicker`, `ReadLogView`); small subviews stay in the
  parent file as `private var fooCard` / `private func section(_:)`.
- Mutations belong on the value type as `mutating func` (`UsageLedger.record`, `.reprice`, `.rename`),
  not on a store. Queries are `static` and take `ledger` + `calendar` as parameters — never reach for a
  singleton from `Domain/`.
- `// MARK: -` sections with noun-phrase names; a doc comment on nearly every type states *why* it
  exists and which bug it prevents. Follow that: explain the constraint, not the mechanics.
- `public` only on the `IQOSClient` surface; `Domain`/`Services`/`Features` are internal.
- `@discardableResult` on store methods that return the new array after a write.

**Commits.** Conventional commits with a scope, lowercase, two clauses joined by "and", no trailing
period, plus a substantive body and a `Version X.Y.Z (build).` trailer when the release version moved:

```
fix(ble): end a read whose link dropped, and read the counters first
feat(settings): show a receipt when a field is saved
```

Scopes in use: `ui`, `ble`, `devices`, `stats`, `report`, `settings`, `healthlock`, `l10n`/`i18n`,
`domain`, `services`, `scan`, `pricing`, plus `chore(release)`. Tags are
`v<major>.<minor>.<patch>`.

## Important Files

| File | Why it matters |
|---|---|
| `iqos_tool/iqos_toolApp.swift` | `@main`; registers `NotificationPresenter` and the BG task **before** the first frame — the reason `DeviceManager` is a singleton |
| `iqos_tool/App/RootView.swift` | `AppShell` (compliance gate) + `AppTab`/`TabView`. A new screen needs a case here |
| `iqos_tool/App/ComplianceGate.swift` | First-run age/region gate; blocks all rendering until answered |
| `iqos_tool/Services/DeviceManager.swift` | ~1500 lines, the spine: BLE lifecycle, refresh loop, health lock, action queue, ledger writes, log, backup. Read it before touching anything user-visible |
| `iqos_tool/IQOSClient/IQOSProtocol.swift` | Register map, frame build/parse, CRC-8, reply kinds, every parser |
| `iqos_tool/IQOSClient/IQOSTransport.swift` | `IQOSTransport` seam + `IQOSDevice` (every device command lives here) |
| `iqos_tool/Domain/UsageLedger.swift` | Ledger schema (`currentVersion = 3`) and counter differencing |
| `iqos_tool/Domain/UsageQuery.swift` | All totals/series/insights; the only place chart math belongs |
| `iqos_tool/Design/DesignSystem.swift` | Card chrome and tokens. Never re-implement a card in a view |
| `PROTOCOL.md` | Reverse-engineered BLE protocol notes: framing, CRC offset, network echo, register table, refusal codes, upstream crate bugs. **Update it with any `IQOSClient/` change** |
| `iqos_tool-Info.plist` | Authoritative plist (`GENERATE_INFOPLIST_FILE = NO`) |
| `iqos_tool.xcodeproj/project.pbxproj` | Targets, synced folders, version numbers |
| `apps.json` | SideStore source manifest: source `identifier` (immutable once published), newest-first `versions[]` with the **published** IPA byte `size`, `appPermissions` mirroring the IPA, and newest-first `news[]`. See *Releasing to SideStore* |
| `packaging/build_local.sh` | `.ipa` + `.ipk` producer, including a hand-written Debian `ar` archive |

## Runtime/Tooling Preferences

- Toolchain: Xcode (CI pins `Xcode_26.4.1`; the project was created with 26.4.1). `xcodebuild` only —
  no `Package.swift`, no `Podfile`, no mint/tuist/xcodegen.
- Source membership is by **file-system-synchronized groups**. Dropping a `.swift` file into an existing
  directory compiles it with no pbxproj edit; a new top-level directory is invisible until a
  `PBXFileSystemSynchronizedRootGroup` is added and attached to a target.
- Swift language mode 5 with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`, `SWIFT_APPROACHABLE_CONCURRENCY = YES`,
  `SWIFT_UPCOMING_FEATURE_MEMBER_IMPORT_VISIBILITY = YES` (import the module that declares a member you use).
  No warnings-as-errors.
- Version lives in `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` — 8 copies each, one per
  target×configuration, bumped by hand. Nothing reads it automatically except `build_local.sh`, which
  reads the built `Info.plist`.
- Bundle ids: app `iqos-tool.iqos-tool`, widget `iqos-tool.iqos-tool.widget`. The jailbreak package id
  `com.jonas7414.iqtool` is intentionally different.
- Release flow: bump versions → commit → `git tag v<version>` → push the tag. The tag triggers
  `.github/workflows/sidestore-release.yml`, which builds the unsigned `.ipa` and publishes it, and
  **only then** is the real IPA size known. `apps.json` is updated from the published asset
  afterwards, on `main` (the tag is not moved). The `.ipk` is never produced by CI.

## Releasing to SideStore

`apps.json` is the manifest SideStore reads, and `v*` tags publish the IPA that it must point at. The
two are ordered: the workflow produces the artifact, the manifest then describes it.

1. **Bump the version.** `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`, eight pairs, by hand — see
   `BUILD.md`. SideStore only offers an upgrade whose `version` is higher than the installed
   `CFBundleShortVersionString`.
2. **Commit, tag, push the tag.**

   ```bash
   git push origin main
   git tag v2.5.6 && git push origin v2.5.6
   ```

   Push workflow files (`.github/workflows/*`) over SSH, or with a token carrying the `workflow`
   scope; `gh`'s default `repo` scope makes GitHub reject the push.
3. **Wait for the run, then read the size off the published asset.** The CI IPA is *not* byte
   identical to `./packaging/build_local.sh` output — v2.5.6 was 3305719 from CI against 3262478
   locally — so never copy the local number into the manifest.

   ```bash
   curl -sS https://api.github.com/repos/MartialBE/iqos_tool/releases/tags/v2.5.6 \
     | jq '.assets[] | "\(.name) \(.size)"'
   ```
4. **Add the `versions[]` entry, newest first.** All five keys are load-bearing: `downloadURL` has to
   resolve, `size` has to equal the asset byte count, `version`/`buildVersion` have to match the IPA's
   `Info.plist` exactly.

   ```json
   {
     "version": "2.5.6",
     "buildVersion": "33",
     "date": "2026-12-06",
     "localizedDescription": "What changed in this release, in one paragraph.",
     "size": 3305719,
     "downloadURL": "https://github.com/MartialBE/iqos_tool/releases/download/v2.5.6/iqos_tool-v2.5.6.ipa",
     "minOSVersion": "26.4"
   }
   ```

   `localizedDescription` here is *what's new in this version*, not the app blurb — the app blurb is
   `apps[0].localizedDescription`.
5. **Add the `news[]` item, newest first.** `identifier` must be unique across the file,
   `date` is ISO 8601, `appID` is the app's `bundleIdentifier`.

   ```json
   {
     "title": "IQ Tool 2.5.6",
     "identifier": "iq-tool-2.5.6",
     "caption": "One sentence, shown in the SideStore news feed.",
     "date": "2026-12-06",
     "tintColor": "0A84FF",
     "appID": "iqos-tool.iqos-tool"
   }
   ```
6. **Keep `appPermissions` truthful.** AltStore/SideStore check declared permissions against the
   downloaded IPA and refuse an install whose permissions do not match. The CI IPA is unsigned, so it
   carries no entitlements (`"entitlements": []`); `privacy` lists the usage-description keys the app
   actually ships (`NSBluetoothAlwaysUsageDescription`). Do not revive the retired
   `NSBluetoothUsageDescription` entry.
7. **Validate and push `main`.**

   ```bash
   jq -e '.identifier, (.news|map(.identifier)|length == (unique|length)), .apps[0].versions[0]' apps.json
   git add apps.json && git commit -m "chore(release): list <version> in the source manifest"
   git push origin main
   ```

Never change the source `identifier` (`io.github.martialbe.iqtool.source`) once published: every
existing user would have to remove the source and add it again. The `bundleIdentifier`
(`iqos-tool.iqos-tool`) must keep matching the app's `PRODUCT_BUNDLE_IDENTIFIER`.

## Known Traps

- **The widget *is* part of the app build.** The app target owns the `Embed Foundation Extensions`
  phase and a target dependency on `iqos_tool_widget`, and the published IPA contains
  `Payload/iqos_tool.app/PlugIns/iqos_tool_widget.appex`. Releases ship the extension.
- **Nothing writes the widget snapshot.** `WidgetBridge.write(_:)` is defined but never called from
  `iqos_tool/`, so `IQOSStatsProvider` always renders `WidgetSnapshot.placeholder`.
- **The app target has no `CODE_SIGN_ENTITLEMENTS`.** `iqos_tool/iqos_tool.entitlements` only reaches a
  signature via `build_local.sh`'s ad-hoc step. Editing it does not affect a normal build — and the App
  Group is not actually available in sideloaded builds, which is why every store falls back to
  `.standard` via `SharedDefaults.shared`.
- **`Shared/` builds into the widget**, which sets `APPLICATION_EXTENSION_API_ONLY = YES`. A
  `UIApplication` reference there breaks that target only.
- **`INFOPLIST_KEY_*` build settings are inert** (`GENERATE_INFOPLIST_FILE = NO`). Edit the plist.
- `BGTaskSchedulerPermittedIdentifiers` in the plist, `UIBackgroundModes` (`bluetooth-central`,
  `fetch`), and `BackgroundRefresh.taskIdentifier` must agree; a mismatch fails silently at runtime and
  only appears as a `warning` log line.
- Deployment target is 26.4 — do not add `#available(iOS 26, *)` guards, and `xcodebuild test` fails
  with a misleading "no destinations" error when no ≥ 26.4 simulator runtime is installed.

## Testing & QA

- Framework: **XCTest only** (no Swift Testing). `final class FooTests: XCTestCase`, `@testable import
  iqos_tool`, one behaviour per method, sentence-style names (`testCounterResetRebaselinesInsteadOfBilling`),
  a class-level doc comment naming the invariant the file pins.
- All 87 unit tests are **synchronous** — no async/await, no expectations. The test target does not set
  default main-actor isolation, so domain types stay callable without annotations: keep new logic in
  `Domain/`/`Shared/` as pure `Sendable` values with `static` functions and it stays synchronous.
- Determinism is non-negotiable and cheap here: pass a frozen UTC `Calendar` (`TimeZone(secondsFromGMT: 0)`),
  fixed instants (`Date(timeIntervalSince1970: 1_800_000_000)`), `now:`/`calendar:` parameters, and
  isolated `UserDefaults(suiteName:)` cleaned up with `removePersistentDomain` in a `defer`. Never
  `UserDefaults.standard`, never a bare `Date()` in a date-sensitive assertion. `AdvertisementThrottle`
  takes the timestamp as an argument rather than a clock.
- Prefer exercising real value types over fakes: `UsageLedger`/`UsageQuery` are mutated directly, and
  relaunch is simulated by constructing a second store over the same defaults. There are no mocks, and
  no `IQOSTransport` fake exists yet — `CoreBluetoothIQOSTransport` is untested, so any new
  `IQOSDevice` command must be verified against the parser tests or on hardware.
- Untested surface (add tests here when changing behaviour): `DeviceManager`, all `Services/*` except
  the stores' persistence, `UsageStore`, all `Features/` views, `Shared/`, the widget, and
  `iqos_toolUITests/` (unmodified Xcode templates).
- No coverage tooling, threshold, or `.xctestplan`, and **CI never runs tests** — it only compiles a
  Release device build on `v*` tags. Running `-only-testing:iqos_toolTests` locally is the only
  verification that exists; do it after any `Domain/`/`Services/` change.
