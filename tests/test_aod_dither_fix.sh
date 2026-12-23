#!/usr/bin/env bash
# Regression test for the AOD/Doze IGC dither histogram fix:
# scripts/aod_dither_fix.py patches Dither::setDisplayState() in the base
# vendor libdither.so so the histogram worker stops in Doze (state 2) as well
# as screen off (state 0), removing the ~543 ms SF composition loop in AOD.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/b"
mkdir -p "$root/vendor/lib64"
python3 - "$root/vendor/lib64/libdither.so" <<'PY'
import sys
prefix = b"ELF" + b"\x00" * (0x29dc - 3)
orig = bytes.fromhex("68c240b9c8000034")
suffix = b"\x00" * 64
open(sys.argv[1], "wb").write(prefix + orig + suffix)
PY

python3 "$repo/scripts/aod_dither_fix.py" "$root" >"$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"
check "condition patched CBZ -> TBZ bit0" python3 - "$root/vendor/lib64/libdither.so" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
sys.exit(0 if d[0x29dc:0x29e4] == bytes.fromhex("68c240b9c8000036")
         and len(d) == 0x29dc + 8 + 64 else 1)
PY
check "original CBZ pattern gone" python3 - "$root/vendor/lib64/libdither.so" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
sys.exit(0 if d.count(bytes.fromhex("68c240b9c8000034")) == 0 else 1)
PY

# idempotent: a second run does not change the file and reports prepared
python3 "$repo/scripts/aod_dither_fix.py" "$root" >"$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "patched pattern not duplicated" python3 - "$root/vendor/lib64/libdither.so" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
sys.exit(0 if d.count(bytes.fromhex("68c240b9c8000036")) == 1 else 1)
PY

# a vendor tree without libdither.so is skipped cleanly
root2="$work/c"
mkdir -p "$root2/vendor/lib64"
check "missing libdither is skipped" \
    python3 "$repo/scripts/aod_dither_fix.py" "$root2"

# an unexpected layout fails loudly instead of silently shipping an unpatched HAL
root3="$work/d"
mkdir -p "$root3/vendor/lib64"
printf 'not-the-expected-pattern' > "$root3/vendor/lib64/libdither.so"
check "unexpected layout fails" bash -c "! python3 '$repo/scripts/aod_dither_fix.py' '$root3' >/dev/null 2>&1"

exit "$fail"
