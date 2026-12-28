#!/usr/bin/env bash
# Regression test for the SDM/HWC power-off mode change fix:
# scripts/sdm_power_off_mode_change_fix.py patches the base vendor composer
# service so HWCDisplay::SetActiveConfigWithConstraints() rejects requests while
# the display power mode is not ON instead of returning success without
# applying the configuration (which leaves A17 SF and the panel out of sync
# after AOD wake and sticks the panel at 60 Hz).
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/b"
mkdir -p "$root/vendor/bin/hw"
python3 - "$root/vendor/bin/hw/vendor.qti.hardware.display.composer-service" <<'PY'
import sys
prefix = b"ELF" + b"\x00" * (0x774fc - 3)
orig = bytes.fromhex("a82641b91f0d0071c80100541f09007180010054")
suffix = b"\x00" * 64
open(sys.argv[1], "wb").write(prefix + orig + suffix)
PY

python3 "$repo/scripts/sdm_power_off_mode_change_fix.py" "$root" >"$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"
check "helper reports patched power-mode check" \
    grep -q 'reject mode changes while display is not ON' "$work/first.out"
check "power-mode check patched to reject non-ON" python3 - "$root/vendor/bin/hw/vendor.qti.hardware.display.composer-service" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
patched = bytes.fromhex("a82641b91f090071410500540d0000141f2003d5")
sys.exit(0 if d[0x774fc:0x774fc + len(patched)] == patched
         and len(d) == 0x774fc + 20 + 64 else 1)
PY
check "original pattern gone" python3 - "$root/vendor/bin/hw/vendor.qti.hardware.display.composer-service" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
sys.exit(0 if d.count(bytes.fromhex("a82641b91f0d0071c80100541f09007180010054")) == 0 else 1)
PY

# idempotent: a second run does not change the file and reports prepared
python3 "$repo/scripts/sdm_power_off_mode_change_fix.py" "$root" >"$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "patched pattern not duplicated" python3 - "$root/vendor/bin/hw/vendor.qti.hardware.display.composer-service" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
patched = bytes.fromhex("a82641b91f090071410500540d0000141f2003d5")
sys.exit(0 if d.count(patched) == 1 else 1)
PY

# a vendor tree without composer-service is skipped cleanly
root2="$work/c"
mkdir -p "$root2/vendor/bin/hw"
python3 "$repo/scripts/sdm_power_off_mode_change_fix.py" "$root2" >"$work/skip.out" 2>&1
check "missing composer-service is skipped" grep -q 'skipped' "$work/skip.out"

# an unexpected layout fails loudly instead of silently shipping an unpatched HAL
root3="$work/d"
mkdir -p "$root3/vendor/bin/hw"
printf 'not-the-expected-pattern' > "$root3/vendor/bin/hw/vendor.qti.hardware.display.composer-service"
check "unexpected layout fails" \
    bash -c "! python3 '$repo/scripts/sdm_power_off_mode_change_fix.py' '$root3' >/dev/null 2>&1"

exit "$fail"
