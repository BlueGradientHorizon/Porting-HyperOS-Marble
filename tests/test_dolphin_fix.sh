#!/usr/bin/env bash
# Regression test for dolphin_fix (port_extras.sh).
#
# Qualcomm libdolphin.so is dlopen()ed by SurfaceFlinger for QTI frame pacing /
# smart-touch / target-FPS perf hints. It reads its enable flag through QTI
# perf_get_prop (AIDL perf2), which is intentionally absent on the port
# (a10f7bd); the callback falls back to default "1" (the Android property
# vendor.perf.dolphin.enable=0 is ignored). Every SF frame hint then logs
# "Dolphin: perf-hal not ready (rc=-1), retry in 1s". dolphin_fix replaces the
# library with a tiny stub so dlopen() fails cleanly and SurfaceFlinger falls
# back to its built-in QtiNullExtension.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { # test-description command...
    local d=$1; shift
    if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi
}

run_fix() { # port log mode
    local pfs=$1 log=$2 mode=$3
    (
        set -u
        P_FS="$pfs"; B_FS="$pfs"; WORK="$work/work"
        DOLPHIN_FIX=$mode
        is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
        log() { echo "LOG $*"; }
        ok() { echo "OK $*"; }
        warn() { echo "WARN $*" >&2; }
        source "$repo/scripts/port_extras.sh"
        dolphin_fix
    ) > "$log" 2>&1
}

fixture() { # root
    mkdir -p "$1/system_ext/lib64" "$1/system/lib64" "$work/work"
    printf 'ELF-original-libdolphin-payload\n' > "$1/system_ext/lib64/libdolphin.so"
    chmod 0640 "$1/system_ext/lib64/libdolphin.so"
}

# Default: the library is replaced by the tiny stub, mode preserved.
a="$work/a"
fixture "$a"
run_fix "$a" "$work/a.log" ""
check "stub written over libdolphin.so" \
    grep -qx 'dolphin disabled by port build' "$a/system_ext/lib64/libdolphin.so"
check "original ELF payload gone" \
    bash -c "! grep -q 'ELF-original' '$a/system_ext/lib64/libdolphin.so'"
check "file mode preserved" test "$(stat -c %a "$a/system_ext/lib64/libdolphin.so")" = 640
check "log reports one stubbed library" grep -q 'disabled in 1 file(s)' "$work/a.log"
check "port.sh calls dolphin_fix" grep -q 'dolphin_fix' "$repo/scripts/port.sh"

# Idempotent: a second run keeps the stub and succeeds.
run_fix "$a" "$work/a2.log" ""
check "second run keeps stub" \
    grep -qx 'dolphin disabled by port build' "$a/system_ext/lib64/libdolphin.so"
check "second run reports one stubbed library" grep -q 'disabled in 1 file(s)' "$work/a2.log"

# Multiple copies on the port tree are all stubbed.
b="$work/b"
fixture "$b"
cp "$b/system_ext/lib64/libdolphin.so" "$b/system/lib64/libdolphin.so"
run_fix "$b" "$work/b.log" ""
check "both copies stubbed" bash -c \
    "grep -qx 'dolphin disabled by port build' '$b/system_ext/lib64/libdolphin.so' &&
     grep -qx 'dolphin disabled by port build' '$b/system/lib64/libdolphin.so'"
check "log reports two libraries" grep -q 'disabled in 2 file(s)' "$work/b.log"

# Disabled: nothing is touched.
c="$work/c"
fixture "$c"
run_fix "$c" "$work/c.log" false
check "DOLPHIN_FIX=false: disabled" grep -q 'dolphin: disabled' "$work/c.log"
check "DOLPHIN_FIX=false: original unchanged" \
    grep -q 'ELF-original-libdolphin-payload' "$c/system_ext/lib64/libdolphin.so"

# Missing library: skipped cleanly.
d="$work/d"
mkdir -p "$d/system_ext/lib64" "$work/work"
run_fix "$d" "$work/d.log" true
check "missing libdolphin.so: skipped" grep -q 'dolphin: libdolphin.so not in the port, skipped' "$work/d.log"

exit "$fail"
