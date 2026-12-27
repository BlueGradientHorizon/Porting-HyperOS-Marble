#!/usr/bin/env bash
# Regression test for the AOD SurfaceFlinger layer flag fix:
# scripts/aod_sf_flag_fix.py patches MiSurfaceFlingerImpl::updateMiFodFlag()
# in the A17 donor libmisurfaceflinger.so so every output layer gets the
# MI_LAYER_AOD bit (0x04000000 in the z-order high byte) while the AOD
# hasAOD state is active, instead of relying on a layer type 0x13 ("AOD")
# that HyperOS 4 SystemUI no longer creates.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

make_fixture() {
    python3 - "$1" <<'PY'
import os
import struct
import sys

root = sys.argv[1]
path = os.path.join(root, "system_ext", "lib64", "libmisurfaceflinger.so")
os.makedirs(os.path.dirname(path), exist_ok=True)
data = bytearray(0x9b680)
data[0:4] = b"\x7fELF"
struct.pack_into("<Q", data, 0x20, 0x40)   # e_phoff
struct.pack_into("<H", data, 0x36, 56)     # e_phentsize
struct.pack_into("<H", data, 0x38, 3)      # e_phnum
# executable LOAD segment (program header index 2)
ph = 0x40 + 2 * 56
struct.pack_into("<IIQQQQQQ", data, ph, 1, 5, 0x40000, 0x40000, 0x40000,
                 0x5b638, 0x5b638, 0x4000)
data[0x5851c:0x5851c + 12] = bytes.fromhex("88826439f70300aa88000037")
data[0x58528:0x58528 + 12] = bytes.fromhex("e80a40b908010432e80a00b9")
with open(path, "wb") as f:
    f.write(data)
PY
}

root="$work/p"
make_fixture "$root"
python3 "$repo/scripts/aod_sf_flag_fix.py" "$root" >"$work/first.out" 2>&1
check "helper succeeds" test -s "$work/first.out"
check "helper reports patched layer flag" \
    grep -q 'updateMiFodFlag: deliver MI_LAYER_AOD' "$work/first.out"
check "call site branches to code cave" python3 - "$root/system_ext/lib64/libmisurfaceflinger.so" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
sys.exit(0 if d[0x58528:0x58534] == bytes.fromhex("460c01141f2003d51f2003d5") else 1)
PY
check "code cave writes conditional MI_LAYER_AOD bit" python3 - "$root/system_ext/lib64/libmisurfaceflinger.so" <<'PY'
import sys
d = open(sys.argv[1], "rb").read()
code = bytes.fromhex(
    "e80a40b908010432090106320a7905128b8a56397f01007128118a1ae80a00b9" "b5f3fe17")
sys.exit(0 if d[0x9b640:0x9b640 + len(code)] == code else 1)
PY
check "executable LOAD segment extended over cave" python3 - "$root/system_ext/lib64/libmisurfaceflinger.so" <<'PY'
import struct
import sys
d = open(sys.argv[1], "rb").read()
off = 0x40 + 2 * 56
filesz, memsz = struct.unpack_from("<QQ", d, off + 32)
sys.exit(0 if filesz == 0x5b680 and memsz == 0x5b680 else 1)
PY

# idempotent: a second run does not change the file and reports prepared
sha1=$(sha256sum "$root/system_ext/lib64/libmisurfaceflinger.so" | cut -d' ' -f1)
python3 "$repo/scripts/aod_sf_flag_fix.py" "$root" >"$work/second.out" 2>&1
sha2=$(sha256sum "$root/system_ext/lib64/libmisurfaceflinger.so" | cut -d' ' -f1)
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "second run leaves file unchanged" test "$sha1" = "$sha2"

# a tree without libmisurfaceflinger.so is skipped cleanly
root2="$work/s"
mkdir -p "$root2/system_ext/lib64"
python3 "$repo/scripts/aod_sf_flag_fix.py" "$root2" >"$work/skip.out" 2>&1
check "missing library is skipped" grep -q 'skipped' "$work/skip.out"

# an unexpected layout fails loudly instead of silently shipping unpatched SF
root3="$work/b"
mkdir -p "$root3/system_ext/lib64"
printf 'not-the-expected-layout' > "$root3/system_ext/lib64/libmisurfaceflinger.so"
check "unexpected layout fails" \
    bash -c "! python3 '$repo/scripts/aod_sf_flag_fix.py' '$root3' >/dev/null 2>&1"

exit "$fail"
