#!/usr/bin/env bash
# Regression test for fix_aod_overlay (port_extras.sh).
#
# Android 17 SystemUI drives the MIUIAod plugin lifecycle (DozeHost enter/hide
# fade animations, MiuiShowStyleController 10 s AOD timeout, onDreamingStarted /
# onSystemUIAction) only from com.android.keyguard.doze.MiuiDozeService. The
# marble base DevicesAndroidOverlay/FrameworksResCommon_Sys point
# config_dozeComponent at the AOSP com.android.systemui.doze.DozeService, so
# the plugin never receives those callbacks (no fade, no timeout, and
# "requested error2" on wake). fix_aod_overlay points config_dozeComponent at
# MiuiDozeService when the donor SystemUI ships it, keeps the legacy
# com.miui.aod fallback, and enables config_dozeSupportsAodWallpaper (the
# framework-res default is false).
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { # test-description command...
    local d=$1; shift
    if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi
}

for t in python3 keytool java apksigner zipalign sha256sum; do
    if ! command -v "$t" >/dev/null 2>&1; then
        echo "skip: $t not available"
        exit 0
    fi
done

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

python3 - "$jar" "$work" <<'PY'
import os, sys, zipfile
jar, work = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(jar) as z:
    names = set(z.namelist())
    aapt2 = next((p for p in ("prebuilt/linux/aapt2", "prebuilt/linux/aapt2_64")
                  if p in names), None)
    framework = next((p for p in ("prebuilt/android-framework.jar",
                                  "brut/androlib/android-framework.jar") if p in names), None)
    if aapt2 is None or framework is None:
        sys.exit("apktool.jar has no linux aapt2/android-framework.jar")
    for src, dst in ((aapt2, "aapt2"), (framework, "android-framework.jar")):
        with open(os.path.join(work, dst), "wb") as fh:
            fh.write(z.read(src))
PY
chmod +x "$work/aapt2"
mkdir -p "$work/apktool_fw"
cp "$work/android-framework.jar" "$work/apktool_fw/1.apk"

# apk_tool from the port toolkit layout (TOOLS_DIR/bin/apktool/apktool). Pass the
# extracted framework via -p: apktool 2.x on CI uses the OS user.home framework
# cache, which does not have it.
mkdir -p "$work/tools/bin/apktool"
cat > "$work/tools/bin/apktool/apktool" <<EOF
#!/bin/sh
cmd=\$1; shift
case \$cmd in
  d|b|if) exec java -jar "$jar" "\$cmd" -p "$work/apktool_fw" "\$@" ;;
  *) exec java -jar "$jar" "\$cmd" "\$@" ;;
esac
EOF
chmod +x "$work/tools/bin/apktool/apktool"

# Minimal static android overlay APK with config_dozeComponent and a bool.
gen_overlay() { # out package doze_component
    local out=$1 pkg=$2 doze=$3 src="$work/src_$2"
    rm -rf "$src"
    mkdir -p "$src/res/values"
    cat > "$src/AndroidManifest.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="$pkg" android:versionCode="1" android:versionName="1.0">
    <uses-sdk android:minSdkVersion="35" android:targetSdkVersion="35" />
    <overlay android:isStatic="true" android:priority="1000" android:targetPackage="android" />
    <application android:hasCode="false" />
</manifest>
EOF
    cat > "$src/res/values/strings.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <string name="config_dozeComponent">$doze</string>
</resources>
EOF
    cat > "$src/res/values/bools.xml" <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<resources>
    <bool name="config_showSysuiShutdown">false</bool>
</resources>
EOF
    "$work/aapt2" compile --dir "$src/res" -o "$src/res.zip"
    "$work/aapt2" link -o "$out" -I "$work/android-framework.jar" \
        --manifest "$src/AndroidManifest.xml" -R "$src/res.zip" --auto-add-overlay
}

# Minimal zip with a classes.dex marker (only enough for fix_aod_overlay's class probe).
gen_systemui() { # out has_miui_doze_service (0|1)
    python3 - "$1" "$2" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("classes.dex", b"Lcom/android/keyguard/doze/MiuiDozeService;\x00"
               if sys.argv[2] == "1" else b"Lcom/android/systemui/doze/DozeService;\x00")
PY
}

decode_overlay() { # apk outdir
    "$work/tools/bin/apktool/apktool" d -f "$1" -o "$2" >/dev/null 2>&1
}

run_fix() { # port log mode
    local pfs=$1 log=$2 mode=$3
    (
        set -u
        P_FS="$pfs"; WORK="$work/work"; SCRIPT_DIR="$repo/scripts"; TOOLS_DIR="$work/tools"
        warn() { echo "WARN $*" >&2; }
        ok()   { echo "OK $*"; }
        log()  { echo "LOG $*"; }
        source "$repo/scripts/port_extras.sh"
        AOD_FIX=$mode fix_aod_overlay
    ) > "$log" 2>&1
}

# A17 donor SystemUI has MiuiDozeService; base overlays point at AOSP DozeService.
a17="$work/a17"
mkdir -p "$a17/product/overlay" "$a17/product/priv-app/MiuiSystemUI" "$work/work"
gen_systemui "$a17/product/priv-app/MiuiSystemUI/MiuiSystemUI.apk" 1
gen_overlay "$a17/product/overlay/DevicesAndroidOverlay.apk" \
    com.miui.systemui.overlay.devices.android \
    "com.android.systemui/com.android.systemui.doze.DozeService"
gen_overlay "$a17/product/overlay/FrameworksResCommon_Sys.apk" \
    android.overlay.common \
    "com.android.systemui/com.android.systemui.doze.DozeService"

run_fix "$a17" "$work/a17.log" auto
check "log reports MiuiDozeService target" \
    grep -q 'AOD: doze target = com.android.systemui/com.android.keyguard.doze.MiuiDozeService' "$work/a17.log"
check "both overlays patched (2)" grep -q 'AOD: 2 overlay(s) patched' "$work/a17.log"

decode_overlay "$a17/product/overlay/DevicesAndroidOverlay.apk" "$work/a17/dec_dev"
decode_overlay "$a17/product/overlay/FrameworksResCommon_Sys.apk" "$work/a17/dec_fw"
check "DevicesAndroidOverlay config_dozeComponent -> MiuiDozeService" \
    grep -q '<string name="config_dozeComponent">com.android.systemui/com.android.keyguard.doze.MiuiDozeService</string>' \
        "$work/a17/dec_dev/res/values/strings.xml"
check "FrameworksResCommon_Sys config_dozeComponent -> MiuiDozeService" \
    grep -q '<string name="config_dozeComponent">com.android.systemui/com.android.keyguard.doze.MiuiDozeService</string>' \
        "$work/a17/dec_fw/res/values/strings.xml"
check "DevicesAndroidOverlay config_dozeSupportsAodWallpaper=true" \
    grep -q '<bool name="config_dozeSupportsAodWallpaper">true</bool>' \
        "$work/a17/dec_dev/res/values/bools.xml"
check "DevicesAndroidOverlay public id for the new bool" \
    grep -qE 'type="bool" name="config_dozeSupportsAodWallpaper" id="0x7f[0-9a-f]{6}"' \
        "$work/a17/dec_dev/res/values/public.xml"
check "patched overlays carry a v2/v3 signature" bash -c \
    "for a in '$a17/product/overlay/DevicesAndroidOverlay.apk' '$a17/product/overlay/FrameworksResCommon_Sys.apk'; do
         apksigner verify -v \"\$a\" 2>/dev/null | grep -qE 'Verified using v(2|3) scheme .*: true' || exit 1
     done"
check "no .idsig sidecar written next to overlays" \
    test -z "$(find "$a17/product/overlay" -name '*.idsig' -print -quit)"

# Idempotent: a second run leaves the overlays unchanged and reports up to date.
sha1=$(sha256sum "$a17/product/overlay/DevicesAndroidOverlay.apk" "$a17/product/overlay/FrameworksResCommon_Sys.apk")
run_fix "$a17" "$work/a17b.log" auto
sha2=$(sha256sum "$a17/product/overlay/DevicesAndroidOverlay.apk" "$a17/product/overlay/FrameworksResCommon_Sys.apk")
check "second run leaves overlays untouched" test "$sha1" = "$sha2"
check "second run reports DevicesAndroidOverlay up to date" \
    grep -q 'AOD: DevicesAndroidOverlay.apk already up to date' "$work/a17b.log"
check "second run reports FrameworksResCommon_Sys up to date" \
    grep -q 'AOD: FrameworksResCommon_Sys.apk already up to date' "$work/a17b.log"

# Disabled: nothing is touched.
off="$work/off"
mkdir -p "$off/product/overlay" "$off/product/priv-app/MiuiSystemUI" "$work/work"
gen_systemui "$off/product/priv-app/MiuiSystemUI/MiuiSystemUI.apk" 1
gen_overlay "$off/product/overlay/DevicesAndroidOverlay.apk" \
    com.miui.systemui.overlay.devices.android \
    "com.android.systemui/com.android.systemui.doze.DozeService"
before=$(sha256sum "$off/product/overlay/DevicesAndroidOverlay.apk")
run_fix "$off" "$work/off.log" false
check "AOD_FIX=false: disabled" grep -q 'AOD: disabled' "$work/off.log"
check "AOD_FIX=false: overlay unchanged" \
    test "$before" = "$(sha256sum "$off/product/overlay/DevicesAndroidOverlay.apk")"

# Legacy SystemUI without MiuiDozeService: fall back to SystemUI DozeService.
old="$work/old"
mkdir -p "$old/product/overlay" "$old/product/priv-app/MiuiSystemUI" "$work/work"
gen_systemui "$old/product/priv-app/MiuiSystemUI/MiuiSystemUI.apk" 0
gen_overlay "$old/product/overlay/DevicesAndroidOverlay.apk" \
    com.miui.systemui.overlay.devices.android \
    "com.miui.aod/com.miui.aod.doze.DozeService"
run_fix "$old" "$work/old.log" auto
decode_overlay "$old/product/overlay/DevicesAndroidOverlay.apk" "$work/old/dec_dev"
check "legacy SystemUI: config_dozeComponent -> SystemUI DozeService" \
    grep -q '<string name="config_dozeComponent">com.android.systemui/com.android.systemui.doze.DozeService</string>' \
        "$work/old/dec_dev/res/values/strings.xml"

# A17 AOD brightness features must stay disabled in the marble device_features sources.
for xml in marble.xml marblein.xml; do
    f="$repo/devices/marble/product/etc/device_features/$xml"
    check "$xml disables support_special_localized_aod_brightness" \
        grep -q '<bool name="support_special_localized_aod_brightness">false</bool>' "$f"
    check "$xml disables is_aod_normal_brightness" \
        grep -q '<bool name="is_aod_normal_brightness">false</bool>' "$f"
    check "$xml disables is_only_support_keycode_goto" \
        grep -q '<bool name="is_only_support_keycode_goto">false</bool>' "$f"
done

exit "$fail"
