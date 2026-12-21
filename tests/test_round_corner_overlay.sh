#!/usr/bin/env bash
# Regression test for fix_round_corner_overlay (port_extras.sh) and
# scripts/round_corner_overlay.py.
#
# A17 MiuiSystemUI gates the ScreenDecorations rounded-corner mask windows
# (RoundCornerTop/RoundCornerBottom, using the marble screen_round_corner_* PNGs
# and new_round_height_* dimens from the base A15 DevicesOverlay.apk) on
# bool/support_round_corner=true (static enable) and
# bool/support_prop_round_corner=false. The port replaces the donor A17
# DevicesOverlay.apk with the marble A15 one, which lacks both flags, so
# ScreenDecorations stays off and the launcher open animation exposes the
# larger smooth screen-corner area as flashing dark corners.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

if ! command -v python3 >/dev/null 2>&1; then
    echo "skip: python3 not available"
    exit 0
fi

# apktool.jar carries prebuilt/linux/aapt2 and prebuilt/android-framework.jar.
jar=${APKTOOL_JAR:-}
if [[ -z $jar || ! -f $jar ]]; then
    for c in "$repo/../bin/fwtools/apktool.jar" "$repo/../bin/apktool/apktool.jar" \
             /media/sf_marble-porting/bin/fwtools/apktool.jar; do
        if [[ -f $c ]]; then jar=$c; break; fi
    done
fi
if [[ -z $jar || ! -f $jar ]]; then
    echo "skip: apktool.jar not available (set APKTOOL_JAR)"
    exit 0
fi

have_sign=1
for t in apksigner zipalign keytool java; do
    command -v "$t" >/dev/null 2>&1 || have_sign=0
done

# aapt2 + framework for building the fixture overlay and inspecting results
python3 - "$jar" "$work/aapt2" "$work/android-framework.jar" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as z:
    names = set(z.namelist())
    if "prebuilt/linux/aapt2" not in names:
        raise SystemExit("missing prebuilt/linux/aapt2 in apktool.jar")
    framework = next((e for e in ("prebuilt/android-framework.jar", "brut/androlib/android-framework.jar")
                      if e in names), None)
    if framework is None:
        raise SystemExit("missing android-framework.jar in apktool.jar")
    with open(sys.argv[2], "wb") as fh:
        fh.write(z.read("prebuilt/linux/aapt2"))
    with open(sys.argv[3], "wb") as fh:
        fh.write(z.read(framework))
PY
chmod +x "$work/aapt2"

# fixture overlay APK (marble A15-shaped DevicesOverlay)
mkdir -p "$work/src/res/values"
cat > "$work/src/AndroidManifest.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="com.miui.systemui.devices.overlay" android:versionCode="1" android:versionName="1.0">
    <uses-sdk android:minSdkVersion="34" android:targetSdkVersion="34" />
    <application android:hasCode="false" android:extractNativeLibs="false" android:label="DevicesOverlay" />
    <overlay android:isStatic="true" android:priority="1" android:targetPackage="com.android.systemui" />
</manifest>
XML
cat > "$work/src/res/values/bools.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <bool name="new_round_corner_size">true</bool>
</resources>
XML
cat > "$work/src/res/values/strings.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="preserve_me">hello</string>
</resources>
XML
(
    cd "$work/src"
    "$work/aapt2" compile --dir res -o "$work/compiled.zip"
    "$work/aapt2" link -o "$work/DevicesOverlay.fixture.apk" --manifest AndroidManifest.xml \
        -I "$work/android-framework.jar" --auto-add-overlay --no-resource-removal "$work/compiled.zip"
)

# toolkit layout expected by apk_tool(): $TOOLS_DIR/bin/apktool/apktool
mkdir -p "$work/tools/bin/apktool"
cat > "$work/tools/bin/apktool/apktool" <<EOF
#!/bin/sh
exec java -jar "$jar" "\$@"
EOF
chmod +x "$work/tools/bin/apktool/apktool"

run_fix() { # port outfile
    local pfs=$1 out=$2
    (
        set -u
        P_FS="$pfs"; WORK="$work/work"; SCRIPT_DIR="$repo/scripts"; TOOLS_DIR="$work/tools"
        warn() { echo "WARN $*" >&2; }
        ok()   { echo "OK $*"; }
        log()  { echo "LOG $*"; }
        source "$repo/scripts/port_extras.sh"
        fix_round_corner_overlay
    ) > "$out" 2>&1
}

port="$work/port"
mkdir -p "$port/product/overlay" "$work/work"
cp "$work/DevicesOverlay.fixture.apk" "$port/product/overlay/DevicesOverlay.apk"
printf 'stale sidecar\n' > "$port/product/overlay/DevicesOverlay.apk.idsig"
apk="$port/product/overlay/DevicesOverlay.apk"

run_fix "$port" "$work/out1"
check "overlay rebuilt" test -s "$apk"
check "stale sidecar removed" test ! -e "$apk.idsig"
check "log reports the added flags" \
    grep -q 'round corner: DevicesOverlay.apk enables the A17 screen corner masks (changed=1 added_bools=2 updated_bools=0 added_public=2)' "$work/out1"

"$work/aapt2" dump xmltree "$apk" --file AndroidManifest.xml > "$work/manifest.txt" 2>/dev/null || true
check "manifest package preserved" \
    grep -q 'package="com.miui.systemui.devices.overlay"' "$work/manifest.txt"
check "manifest overlay target preserved" \
    grep -q 'targetPackage(0x01010021)="com.android.systemui"' "$work/manifest.txt"
check "manifest static overlay preserved" \
    grep -q 'isStatic(0x0101055a)=true' "$work/manifest.txt"

"$work/aapt2" dump resources "$apk" > "$work/resources.txt" 2>/dev/null || true
check "support_round_corner is true" \
    bash -c "grep -A1 'bool/support_round_corner' '$work/resources.txt' | grep -q 'true'"
check "support_prop_round_corner is false" \
    bash -c "grep -A1 'bool/support_prop_round_corner' '$work/resources.txt' | grep -q 'false'"
check "new_round_corner_size preserved" \
    bash -c "grep -A1 'bool/new_round_corner_size' '$work/resources.txt' | grep -q 'true'"
check "string resource preserved" \
    bash -c "grep -A1 'string/preserve_me' '$work/resources.txt' | grep -q 'hello'"
check "new bools are public" \
    bash -c "grep -q 'bool/support_round_corner PUBLIC' '$work/resources.txt' && grep -q 'bool/support_prop_round_corner PUBLIC' '$work/resources.txt'"

if [[ $have_sign -eq 1 ]]; then
    check "overlay has a v2/v3 APK signature" \
        bash -c "apksigner verify -v --min-sdk-version 28 '$apk' 2>/dev/null | grep -qE 'Verified using v(2|3) scheme .*: true'"
fi

# idempotent: second run sees the flags and leaves the signed APK untouched
before=$(sha256sum "$apk" | cut -d' ' -f1)
run_fix "$port" "$work/out2"
after=$(sha256sum "$apk" | cut -d' ' -f1)
check "second run reports already patched" \
    grep -q 'round corner: DevicesOverlay.apk already enables the A17 screen corner masks' "$work/out2"
check "second run leaves the APK byte-identical" test "$before" = "$after"

# missing overlay -> skipped, no failure
port2="$work/port2"
mkdir -p "$port2/product/overlay"
run_fix "$port2" "$work/out3"
check "missing overlay: skipped" \
    grep -q 'round corner: product/overlay/DevicesOverlay.apk not in the port, skipped' "$work/out3"
check "missing overlay: nothing written" test ! -e "$port2/product/overlay/DevicesOverlay.apk"

exit "$fail"
