#!/usr/bin/env bash
# Regression test for the stock Gboard / camera defaults and the removal of
# bundled modified apps, default system APKs and framework bytecode patching.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

GBOARD_URL="https://github.com/BlueGradientHorizon/hyperos-porting-apks/raw/refs/heads/main/com.google.android.inputmethod.latin.apkm"

# defaults without any env override
unset YOUTUBE_APK YOUTUBE_MUSIC_APK GALLERY_APK MEDIAEDITOR_APK CAMERA_APK APPS_FROM_URL
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*"; exit 1; }
SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_apps.sh
source "$repo/scripts/port_apps.sh"

check "port.sh Gboard default URL is stock Gboard fallback" grep -qF "$GBOARD_URL" "$repo/scripts/port.sh"
check "port.sh Gboard expected package is stock" \
    grep -q '^GBOARD_PACKAGE=${GBOARD_PACKAGE:-com.google.android.inputmethod.latin}' "$repo/scripts/port.sh"
check "port.sh has no modified Gboard package left" \
    bash -c "! grep -q 'com.charlie.android.inputmethod.latin' '$repo/scripts/port.sh'"
check "port_apps.sh has no YouTube/Morphe/Gallery/MediaEditor defaults" \
    bash -c "! grep -qE 'YOUTUBE_APK|YOUTUBE_MUSIC_APK|morphe|Morphe|GALLERY_APK|MEDIAEDITOR_APK|gallery|mediaeditor' '$repo/scripts/port_apps.sh'"

# URL checking covers the camera default
check_url() { printf 'CHECK %s %s\n' "$1" "$2"; }
apps_check_urls > "$work/urls.out"
check "Camera URL checked at stage 0" grep -q '^CHECK CAMERA_APK ' "$work/urls.out"
check "no Gallery/MediaEditor URL check" \
    bash -c "! grep -qE 'CHECK (GALLERY|MEDIAEDITOR)_APK' '$work/urls.out'"

# Orchestration: camera installed by default, YouTube / Gallery / MediaEditor are gone
WORK="$work/apps_work"
apps_install() { printf 'INSTALL %s|%s|%s|%s\n' "$1" "$2" "$3" "$4"; }
apps_from_url > "$work/apps.out"
check "camera installed by default" grep -q '^INSTALL camera|com.android.camera|' "$work/apps.out"
check "YouTube not installed" bash -c "! grep -q '^INSTALL youtube' '$work/apps.out'"
check "gallery/mediaeditor not installed" \
    bash -c "! grep -qE '^INSTALL (gallery|mediaeditor)\\|' '$work/apps.out'"
APPS_FROM_URL=false apps_from_url > "$work/apps-off.out"
check "APPS_FROM_URL=false disables URL installs" \
    bash -c "! grep -q '^INSTALL ' '$work/apps-off.out'"

# add_gboard(): keep donor stock Gboard, or install fallback APK / bundle with splits
python3 - "$work/fake_gboard.apk" "$work/fake_split.apk" "$work/fake_bundle.apk" <<'PY'
import struct, sys, zipfile

def spool(strings):
    data, offs = b"", []
    for s in strings:
        offs.append(len(data))
        b = s.encode()
        data += bytes([len(s), len(b)]) + b + b"\x00"
    hsize = 28
    total = hsize + 4 * len(strings) + len(data)
    head = struct.pack("<HHIIIIII", 0x0001, hsize, total, len(strings), 0, 0x100,
                       hsize + 4 * len(strings), 0)
    return head + struct.pack("<%dI" % len(strings), *offs) + data

def make_apk(path, lib):
    strings = ["manifest", "package", "com.google.android.inputmethod.latin"]
    pool = spool(strings)
    attr = struct.pack("<IIIHBBI", 0xffffffff, 1, 2, 8, 0, 3, 2)
    ext = struct.pack("<IIHHHHHH", 0xffffffff, 0, 20, 20, 1, 0, 0, 0)
    node = struct.pack("<II", 1, 0)
    elem = struct.pack("<HHI", 0x0102, 16, 8 + len(node) + len(ext) + len(attr)) + node + ext + attr
    manifest = struct.pack("<HHI", 0x0003, 8, 8 + len(pool) + len(elem)) + pool + elem
    with zipfile.ZipFile(path, "w") as z:
        z.writestr("AndroidManifest.xml", manifest)
        z.writestr("lib/arm64-v8a/" + lib, b"fake")

make_apk(sys.argv[1], "libgboard_test.so")
make_apk(sys.argv[2], "libgboard_split.so")
with zipfile.ZipFile(sys.argv[3], "w") as z:
    z.write(sys.argv[1], "base.apk")
    z.write(sys.argv[2], "split_config.hdpi.apk")
    z.writestr("info.json", "{}")
PY
eval "$(sed -n '/^add_gboard()/,/^}/p' "$repo/scripts/port.sh")"
# shellcheck disable=SC2034  # consumed by the evaluated add_gboard()
GBOARD_DIR=product/app/LatinImeGoogle
# shellcheck disable=SC2034
GBOARD_PACKAGE=com.google.android.inputmethod.latin

# 1. donor stock Gboard is kept, duplicate donor copy dropped, no download
P_FS="$work/fs_donor"
mkdir -p "$P_FS/product/app/LatinImeGoogle" "$P_FS/product/app/OldGboard" "$work/dl_donor"
cp "$work/fake_gboard.apk" "$P_FS/product/app/LatinImeGoogle/LatinImeGoogle.apk"
cp "$work/fake_gboard.apk" "$P_FS/product/app/OldGboard/Gboard.apk"
fetch() { printf 'FETCH %s\n' "$1"; echo "$1"; }
# shellcheck disable=SC2034
GBOARD_APK="$work/fake_gboard.apk"
# shellcheck disable=SC2034
WORK="$work/gboard_donor_work"; mkdir -p "$WORK"
add_gboard > "$work/gboard_donor.out" 2>&1
check "donor stock Gboard kept in place" \
    test -s "$P_FS/product/app/LatinImeGoogle/LatinImeGoogle.apk"
check "donor duplicate Gboard copy removed" test ! -e "$P_FS/product/app/OldGboard"
check "donor duplicate warning logged" \
    grep -q 'Gboard: duplicate donor copy in product/app/OldGboard removed' "$work/gboard_donor.out"
check "donor stock Gboard kept message logged" \
    grep -q 'Gboard: donor stock com.google.android.inputmethod.latin kept in product/app/LatinImeGoogle' "$work/gboard_donor.out"
check "donor stock Gboard does not download fallback" \
    bash -c "! grep -q '^FETCH ' '$work/gboard_donor.out'"
check "donor stock Gboard package recorded" test "$GBOARD_PKG_REAL" = "com.google.android.inputmethod.latin"
check "donor stock Gboard dir recorded" test "$GBOARD_DONOR_DIR" = "product/app/LatinImeGoogle"

# 2. donor without Gboard gets the fallback single APK and native libs
P_FS="$work/fs_apk"
mkdir -p "$P_FS/product/app" "$work/dl_apk"
fetch() { echo "$1"; }
# shellcheck disable=SC2034
GBOARD_APK="$work/fake_gboard.apk"
# shellcheck disable=SC2034
WORK="$work/gboard_apk_work"; mkdir -p "$WORK"
add_gboard > "$work/gboard_apk.out" 2>&1
check "fallback Gboard APK installed as system app" \
    test -s "$P_FS/product/app/LatinImeGoogle/LatinImeGoogle.apk"
check "fallback Gboard native lib extracted" \
    test -s "$P_FS/product/app/LatinImeGoogle/lib/arm64/libgboard_test.so"
check "fallback Gboard success logged" \
    grep -q 'Gboard: com.google.android.inputmethod.latin -> product/app/LatinImeGoogle/LatinImeGoogle.apk' "$work/gboard_apk.out"

# 3. donor without Gboard gets the fallback bundle base + splits and all native libs
P_FS="$work/fs_bundle"
mkdir -p "$P_FS/product/app" "$work/dl_bundle"
fetch() { echo "$1"; }
# shellcheck disable=SC2034
GBOARD_APK="$work/fake_bundle.apk"
# shellcheck disable=SC2034
WORK="$work/gboard_bundle_work"; mkdir -p "$WORK"
add_gboard > "$work/gboard_bundle.out" 2>&1
check "fallback Gboard bundle base installed" \
    test -s "$P_FS/product/app/LatinImeGoogle/LatinImeGoogle.apk"
check "fallback Gboard bundle split installed" \
    test -s "$P_FS/product/app/LatinImeGoogle/split_config.hdpi.apk"
check "fallback Gboard bundle base lib extracted" \
    test -s "$P_FS/product/app/LatinImeGoogle/lib/arm64/libgboard_test.so"
check "fallback Gboard bundle split lib extracted" \
    test -s "$P_FS/product/app/LatinImeGoogle/lib/arm64/libgboard_split.so"
check "fallback Gboard bundle logged" \
    grep -q 'Gboard: GBOARD_APK is a bundle: base + 1 splits' "$work/gboard_bundle.out"

# Workflow: no Gboard/YouTube/YOUTUBE branding inputs or toggles, input cap stays <= 25
python3 - "$repo/.github/workflows/port-hyperos.yml" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
block = text.split("  workflow_dispatch:", 1)[1].split("\npermissions:", 1)[0]
names = re.findall(r"^      ([A-Za-z0-9_-]+):\s*$", block, re.M)
assert len(names) <= 25, "workflow_dispatch inputs = %d (>25): %s" % (len(names), names)
for bad in ("gboard", "youtube", "ytmusic", "yt_music", "rom_author", "gallery", "mediaeditor"):
    assert not any(bad in n.lower() for n in names), (bad, names)
assert "gboard_apk_url" not in text
assert "inputs.youtube" not in text.lower() and "inputs.gboard" not in text.lower()
assert "GBOARD_APK: ${{" not in text
assert "GBOARD_PACKAGE: com.google.android.inputmethod.latin" in text
assert "ROM_AUTHOR" not in text
assert "GALLERY_APK" not in text and "MEDIAEDITOR_APK" not in text
print("ok: no Gboard/YouTube/branding workflow options, %d inputs" % len(names))
PY
check "workflow has no app/branding options and stays under input cap" true

# Removed features must stay gone
for f in \
    scripts/ydos_branding.py scripts/ydos_logo.xml scripts/apk_logo_patch.py scripts/rom_branding.py \
    scripts/framework_sigpatch.py scripts/jar_smali_patch.py \
    prebuilts/MIUISystemUIPlugin prebuilts/default_apps \
    .github/workflows/patch-settings-apk.yml \
    tests/test_ydos_branding.sh tests/test_apk_logo_patch.sh \
    tests/test_framework_sigpatch.sh tests/test_systemui_plugin.sh; do
    check "removed: $f" test ! -e "$repo/$f"
done
check "port.sh no longer calls removed hooks" \
    bash -c "! grep -qE 'ydos_branding|rom_branding|framework_sigpatch_install|default_apps_install|systemui_plugin_install|installer_branding|jar_smali_patch' '$repo/scripts/port.sh'"
check "port_extras.sh no longer has branding/sigpatch" \
    bash -c "! grep -qE 'ydos_branding|rom_branding|ROM_AUTHOR|BRANDING_|framework_sigpatch|FRAMEWORK_SIGPATCH|sigpatch' '$repo/scripts/port_extras.sh'"

exit "$fail"
