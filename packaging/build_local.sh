#!/bin/bash
# Build IQ Tool locally and emit both installable artifacts.
#
#   ./packaging/build_local.sh            rootless (.ipk at /var/jb)
#   IPK_ROOTFUL=1 ./packaging/build_local.sh   rootful (.ipk at /Applications)
#
# Outputs, in dist/:
#   iqos_tool-<version>.ipa                     unsigned, for SideStore/AltStore
#   com.jonas7414.iqtool_<version>_<arch>.ipk   jailbreak package
#
# The version comes from the built Info.plist, so bump MARKETING_VERSION in the
# project rather than editing this script.

set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$(pwd)
DIST="$ROOT/dist"
DERIVED="${DERIVED:-/tmp/iqos_tool_dd}"

# xcode-select points at the Command Line Tools on some setups, which makes
# xcodebuild complain about the Xcode licence. Naming DEVELOPER_DIR directly
# works regardless.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
if [ ! -d "$DEVELOPER_DIR" ]; then
    echo "error: Xcode not found at $DEVELOPER_DIR" >&2
    echo "       set DEVELOPER_DIR to your Xcode's Contents/Developer" >&2
    exit 1
fi

echo "== building (Release, iphoneos, unsigned)"
xcodebuild \
    -project iqos_tool.xcodeproj \
    -scheme iqos_tool \
    -configuration Release \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath "$DERIVED" \
    CODE_SIGNING_ALLOWED=NO \
    build >/dev/null

APP="$DERIVED/Build/Products/Release-iphoneos/iqos_tool.app"
[ -d "$APP" ] || { echo "error: $APP missing" >&2; exit 1; }

plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Info.plist"; }
VERSION=$(plist CFBundleShortVersionString)
BUILD=$(plist CFBundleVersion)
BUNDLE_ID=$(plist CFBundleIdentifier)
# Jailbreak packages use a reverse-DNS identifier of their own; the app keeps
# its bundle id.
PACKAGE_ID="com.jonas7414.iqtool"
echo "   $BUNDLE_ID $VERSION ($BUILD)"

mkdir -p "$DIST"

# The app ships unsigned for SideStore; an .ipk needs at least an ad-hoc
# signature or iOS refuses to launch it. Sign a copy so the .ipa stays clean.
#
# Inside out: an app that carries an extension is only validly signed when the
# extension under PlugIns/ was signed first. Signing the container alone leaves
# the .appex with no signature of its own, and iOS then refuses the whole app.
echo "== signing a copy ad-hoc (keeps the App Group entitlement)"
SIGNED=$(mktemp -d)/iqos_tool.app
cp -R "$APP" "$SIGNED"

sign_nested() {
    local target=$1 entitlements=${2:-}
    if [ -n "$entitlements" ] && [ -f "$entitlements" ]; then
        codesign --force --sign - --timestamp=none \
            --entitlements "$entitlements" \
            --generate-entitlement-der "$target" 2>/dev/null
    else
        codesign --force --sign - --timestamp=none "$target" 2>/dev/null
    fi
}

for appex in "$SIGNED"/PlugIns/*.appex; do
    [ -d "$appex" ] || continue
    # One directory per target, so the entitlements sit next to the sources.
    name=$(basename "$appex" .appex)
    echo "   signing $(basename "$appex")"
    sign_nested "$appex" "$name/$name.entitlements"
done

sign_nested "$SIGNED" iqos_tool/iqos_tool.entitlements
codesign --verify --deep --strict "$SIGNED" 2>/dev/null \
    || echo "warning: the signed copy did not verify" >&2

echo "== packaging .ipa"
IPA="$DIST/iqos_tool-$VERSION.ipa"
rm -rf "$(dirname "$IPA")/Payload.tmp"
WORK=$(mktemp -d)
mkdir -p "$WORK/Payload"
cp -R "$APP" "$WORK/Payload/"
( cd "$WORK" && /usr/bin/zip -qry "$IPA" Payload )
rm -rf "$WORK"

echo "== packaging .ipk"
if [ "${IPK_ROOTFUL:-0}" = "1" ]; then
    PREFIX="/"
    ARCH="iphoneos-arm"
else
    PREFIX="/var/jb/"
    ARCH="iphoneos-arm64"
fi
INSTALL_DIR="${PREFIX}Applications"
IPK="$DIST/${PACKAGE_ID}_${VERSION}_${ARCH}.ipk"

python3 - "$SIGNED" "$IPK" "$VERSION" "$BUILD" "$PACKAGE_ID" "$INSTALL_DIR" "$ARCH" "$PREFIX" <<'PY'
import io
import os
import sys
import tarfile

app, ipk, version, build, package_id, install_dir, arch, prefix = sys.argv[1:9]
install_dir = install_dir if install_dir.startswith("/") else "/" + install_dir
prefix = prefix if prefix.startswith("/") else "/" + prefix

APP_NAME = "IQ Tool.app"
DATA_PREFIX = "." + install_dir.rstrip("/")

def plist_value(app, key):
    """Read one Info.plist string without pulling in a plist dependency."""
    import plistlib
    with open(os.path.join(app, "Info.plist"), "rb") as handle:
        return plistlib.load(handle)[key]

def add_tree(tar, root, arc_root):
    """Add `root` under `arc_root`, root-owned, deterministic mtimes."""
    entries = []
    for base, dirs, files in os.walk(root):
        dirs.sort()
        files.sort()
        rel = os.path.relpath(base, root)
        arc = arc_root if rel == "." else f"{arc_root}/{rel}"
        entries.append((base, arc, True))
        for name in files:
            entries.append((os.path.join(base, name), f"{arc}/{name}", False))
    for path, arc, is_dir in sorted(entries, key=lambda e: e[1]):
        info = tar.gettarinfo(path, arc)
        info.uid = info.gid = 0
        info.uname = info.gname = "root"
        info.mtime = int(os.environ.get("SOURCE_DATE_EPOCH", "0")) or info.mtime
        if is_dir:
            info.mode = 0o755
            tar.addfile(info)
        else:
            info.mode = 0o755 if os.access(path, os.X_OK) else 0o644
            with open(path, "rb") as handle:
                tar.addfile(info, handle)

def targz(path, build_entries):
    with open(path, "wb") as raw:
        # GNU format so apt's tar accepts it; gzip for the transport.
        with tarfile.open(fileobj=raw, mode="w:gz", format=tarfile.GNU_FORMAT) as tar:
            build_entries(tar)

def control_tar(tar):
    control = f"""Package: {package_id}
Name: IQ Tool
Version: {version}
Architecture: {arch}
Description: Bluetooth utility for supported IQOS devices.
 Shows battery, lifetime usage counters, firmware and product code, and
 exposes the device settings the firmware actually accepts.
Maintainer: jonas7414
Author: jonas7414
Section: Utilities
Installed-Size: {sum(os.path.getsize(os.path.join(b, f)) for b, _, fs in os.walk(app) for f in fs) // 1024}
"""
    payload = control.encode()
    info = tarfile.TarInfo("./control")
    info.size = len(payload)
    info.mode = 0o644
    info.uid = info.gid = 0
    info.uname = info.gname = "root"
    tar.addfile(info, io.BytesIO(payload))

    # uicache is what makes the icon appear; rootless prefixes everything.
    postinst = f"""#!/bin/sh
set -e
APP="{install_dir}/{APP_NAME}"
chown -R root:wheel "$APP" 2>/dev/null || true
chmod 755 "$APP/{executable}" 2>/dev/null || true
uicache -p "$APP" 2>/dev/null || uicache -a 2>/dev/null || true
exit 0
"""
    payload = postinst.encode()
    info = tarfile.TarInfo("./postinst")
    info.size = len(payload)
    info.mode = 0o755
    info.uid = info.gid = 0
    info.uname = info.gname = "root"
    tar.addfile(info, io.BytesIO(payload))

    payload = b"#!/bin/sh\nset -e\nuicache -a 2>/dev/null || true\nexit 0\n"
    info = tarfile.TarInfo("./postrm")
    info.size = len(payload)
    info.mode = 0o755
    info.uid = info.gid = 0
    info.uname = info.gname = "root"
    tar.addfile(info, io.BytesIO(payload))

def data_tar(tar):
    info = tarfile.TarInfo(DATA_PREFIX)
    info.type = tarfile.DIRTYPE
    info.mode = 0o755
    info.uid = info.gid = 0
    info.uname = info.gname = "root"
    tar.addfile(info)
    add_tree(tar, app, f"{DATA_PREFIX}/{APP_NAME}")

executable = plist_value(app, "CFBundleExecutable")

work = os.path.dirname(ipk)
control_path = os.path.join(work, ".control.tar.gz")
data_path = os.path.join(work, ".data.tar.gz")
targz(control_path, control_tar)
targz(data_path, data_tar)

# .ipk is a Debian archive: an `ar` with debian-binary, control, then data.
# Written by hand because macOS ships BSD ar, and apt expects the GNU layout.
def ar_member(out, name, path):
    body = open(path, "rb").read()
    header = "%-16s%-12s%-6s%-6s%-8s%-10s`\n" % (name, "0", "0", "0", "100644", len(body))
    out.write(header.encode())
    out.write(body)
    if len(body) % 2:
        out.write(b"\n")

with open(ipk, "wb") as out:
    out.write(b"!<arch>\n")
    debian_binary = os.path.join(work, ".debian-binary")
    with open(debian_binary, "wb") as handle:
        handle.write(b"2.0\n")
    ar_member(out, "debian-binary", debian_binary)
    ar_member(out, "control.tar.gz", control_path)
    ar_member(out, "data.tar.gz", data_path)
    os.remove(debian_binary)

os.remove(control_path)
os.remove(data_path)
print(f"   {os.path.basename(ipk)}")
PY

rm -rf "$(dirname "$SIGNED")"

echo
echo "artifacts:"
ls -lh "$DIST" | tail -n +2
