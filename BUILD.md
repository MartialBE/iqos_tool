# Building IQ Tool

Everything is built with `xcodebuild` on a Mac. There is no SPM, CocoaPods, fastlane, or code
generator: the project has no third-party dependencies, so a checkout plus Xcode is the whole
toolchain.

| | |
|---|---|
| Requirements | macOS, Xcode with an iOS SDK **≥ 26.4**, an iPhone or an iOS ≥ 26.4 simulator runtime |
| Deployment target | iOS 26.4 (`IPHONEOS_DEPLOYMENT_TARGET`) |
| Artifacts | `dist/iqos_tool-<version>.ipa` (unsigned) and `dist/com.jonas7414.iqtool_<version>_<arch>.ipk` |
| Version source | `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` in `iqos_tool.xcodeproj/project.pbxproj` |

```bash
git clone https://github.com/MartialBE/iqos_tool.git
cd iqos_tool
xcodebuild -version        # confirm an iOS SDK >= 26.4 is selected
```

## Build both artifacts

```bash
./packaging/build_local.sh
```

That one command does the whole release locally:

1. `xcodebuild` compiles a **Release, `iphoneos`, unsigned** build into a temporary derived-data
   directory.
2. Reads the version out of the built `Info.plist` — never out of the script.
3. Signs a *copy* ad-hoc with `iqos_tool/iqos_tool.entitlements`, so the `.ipa` stays unsigned (that
   is what SideStore wants) while the `.ipk` gets a signature iOS will accept.
4. Zips `Payload/` into `dist/iqos_tool-<version>.ipa`.
5. Assembles the Debian archive by hand — `debian-binary`, `control.tar.gz` (with `postinst` running
   `uicache`), `data.tar.gz` — because macOS ships BSD `ar` and apt expects the GNU layout.

Rootful (jailbreak at `/`, package arch `iphoneos-arm`) instead of the default rootless `/var/jb/`:

```bash
IPK_ROOTFUL=1 ./packaging/build_local.sh
```

Useful knobs:

| Variable | Default | Purpose |
|---|---|---|
| `DERIVED` | `/tmp/iqos_tool_dd` | Where intermediate build products land |
| `DEVELOPER_DIR` | `/Applications/Xcode.app/Contents/Developer` | Which Xcode is used |
| `SOURCE_DATE_EPOCH` | unset (real mtimes) | Reproducible `.ipk` archives |
| `IPK_ROOTFUL` | `0` | `1` targets `/Applications` instead of `/var/jb/Applications` |

The script writes both files into `dist/`, which is gitignored — never commit build output.

## Build without packaging

Compile check only. Fastest gate: no signing, no simulator runtime, and it still catches
whole-module-only errors because it builds for the device architecture.

```bash
xcodebuild -project iqos_tool.xcodeproj -scheme iqos_tool \
  -configuration Debug -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/iqos_build CODE_SIGNING_ALLOWED=NO build
```

Simulator flavour (compiles the same sources against the simulator SDK):

```bash
xcodebuild build-for-testing -project iqos_tool.xcodeproj -scheme iqos_tool \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/iqos_build CODE_SIGNING_ALLOWED=NO
```

Xcode itself works as usual:

```bash
open iqos_tool.xcodeproj
```

Set a development team in *Signing & Capabilities* if you want to run on a device from Xcode. Note
that the app target has **no** `CODE_SIGN_ENTITLEMENTS`; the entitlements file only reaches a
signature through `build_local.sh`. Nothing in a normal build depends on it — the App Group is
unavailable in sideloaded builds anyway, and every store falls back to `UserDefaults.standard`
through `SharedDefaults.shared`.

## Tests

The unit suite rides the app scheme; there is no separate test scheme. It needs an installed
simulator runtime ≥ 26.4 — without one, `xcodebuild test` fails with a misleading "no destinations"
error rather than saying the runtime is missing.

```bash
# Whole unit suite
xcodebuild test -project iqos_tool.xcodeproj -scheme iqos_tool \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -only-testing:iqos_toolTests \
  -derivedDataPath /tmp/iqos_build CODE_SIGNING_ALLOWED=NO

# One class, or one method
-only-testing:iqos_toolTests/UsageLedgerTests
-only-testing:iqos_toolTests/UsageLedgerTests/testCounterResetRebaselinesInsteadOfBilling
```

List what is actually installed before picking a destination:

```bash
xcrun simctl list runtimes
xcrun simctl list devices available | grep -A3 'iOS 2'
```

`LocalizationFormatTests` is the static gate for the three `.strings` catalogs: a key added to
`en.lproj` but not `zh-Hans`/`zh-Hant` — or a `String(format:)` whose specifiers do not match its
arguments — fails that class and nothing else. Run it after touching any UI string.

## Bumping the version

`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` each appear **eight times** in
`project.pbxproj`, once per target × configuration, and are bumped by hand. Nothing reads them
automatically; `build_local.sh` reads the version out of the built `Info.plist`.

```bash
sed -i '' 's/MARKETING_VERSION = 2.4.0;/MARKETING_VERSION = 2.4.1;/g; \
           s/CURRENT_PROJECT_VERSION = 26;/CURRENT_PROJECT_VERSION = 27;/g' \
  iqos_tool.xcodeproj/project.pbxproj

# both counters must now read 8
grep -c "MARKETING_VERSION" iqos_tool.xcodeproj/project.pbxproj
grep -c "CURRENT_PROJECT_VERSION" iqos_tool.xcodeproj/project.pbxproj
```

Then rebuild. SideStore compares the version string, so a rebuilt IPA has to carry a higher
`MARKETING_VERSION` to be offered as an upgrade.

## Publishing to the SideStore source

`apps.json` is the manifest SideStore reads, so it has to describe the artifact CI published, not the
one `build_local.sh` produced. Those are not byte identical — v2.5.6 came out at 3305719 bytes from
CI against 3262478 locally — and SideStore compares the declared `size` against the download. Order
matters: push the tag, let the workflow publish the IPA, then write the entries from that asset.

```bash
# 1. push the tag; .github/workflows/sidestore-release.yml builds and publishes the unsigned IPA
git tag v2.5.6 && git push origin v2.5.6

# 2. take the byte count and URL off the published asset
curl -sS https://api.github.com/repos/MartialBE/iqos_tool/releases/tags/v2.5.6 \
  | jq -r '.assets[] | "\(.size) \(.browser_download_url)"'

# 3. add the entry and the news item, newest first, then commit on main; the tag stays put
jq -e . apps.json >/dev/null && echo valid
git add apps.json && git commit -m "chore(release): list 2.5.6 in the source manifest"
git push origin main
```

Both entries, newest first in their arrays:

```json
"versions": [
  {
    "version": "2.5.6",
    "buildVersion": "33",
    "date": "2026-12-06",
    "localizedDescription": "What changed in this release.",
    "size": 3305719,
    "downloadURL": "https://github.com/MartialBE/iqos_tool/releases/download/v2.5.6/iqos_tool-v2.5.6.ipa",
    "minOSVersion": "26.4"
  }
],
"news": [
  {
    "title": "IQ Tool 2.5.6",
    "identifier": "iq-tool-2.5.6",
    "caption": "One sentence for the news feed.",
    "date": "2026-12-06",
    "tintColor": "0A84FF",
    "appID": "iqos-tool.iqos-tool"
  }
]
```

`version` and `buildVersion` must match the IPA's `Info.plist` exactly or SideStore will not offer the
update, and `localizedDescription` here is the release note — the app blurb is
`apps[0].localizedDescription`. `appPermissions` has to mirror the IPA, and the source `identifier` is
permanent once published. [`AGENTS.md`](AGENTS.md), section *Releasing to SideStore*, has the full
checklist. The `.ipk` is never produced by CI; run `build_local.sh` for it.

## Installing what you built

| Artifact | How |
|---|---|
| `.ipa` | SideStore / AltStore: import the file, or add the source URL and let it upgrade. The IPA is unsigned on purpose — the sideloader signs it with your Apple ID |
| `.ipk` | Jailbroken device with Sileo/Zebra: `dpkg -i` or open the file. Rootless installs to `/var/jb/Applications/IQ Tool.app`, rootful to `/Applications`; `postinst` runs `uicache` so the icon appears |

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `xcode-select: error: tool 'xcodebuild' requires Xcode` | Only the Command Line Tools are selected. `sudo xcode-select -s /Applications/Xcode.app` or set `DEVELOPER_DIR` |
| Xcode licence complaint during `build_local.sh` | Same cause; the script defaults `DEVELOPER_DIR` to `/Applications/Xcode.app/Contents/Developer` |
| `xcodebuild: error: Unable to find a destination matching…` for `test` | No simulator runtime ≥ 26.4 installed. The deployment target is 26.4, so an older runtime will not run the tests |
| App launches but stores behave oddly after sideload | Expected: the App Group entitlement is missing, `SharedDefaults` falls back to `UserDefaults.standard`. `container_create_or_lookup_app_group_path_by_app_group_identifier: client is not entitled` in Console is that, not a bug in your build |
| `Registration rejected; … is not advertised in the application's Info.plist` | `BGTaskSchedulerPermittedIdentifiers` and `BackgroundRefresh.taskIdentifier` disagree |
| Widget renders zeros | The extension is embedded in the app but nothing writes the snapshot it reads; see README > Known limitations |

## Verifying a change to the client

`CoreBluetoothIQOSTransport` is not covered by tests, so any new device command has to be checked on
hardware against a real device: send the setter, read the type-0 verdict, then read the value back
and compare. `PROTOCOL.md` documents the framing, CRC offset, and register map — update it in the
same commit as any `iqos_tool/IQOSClient/` change.
