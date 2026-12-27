#!/usr/bin/env bash
# Regression test for memory_extension_fix (port_extras.sh).
#
# The donor enables Xiaomi ExtM on first boot with persist.miui.extm.enable=1 in
# product/etc/build.prop and system_ext/etc/build.prop; system_perf_init then picks
# the 4 GB default (perfinit_bdsize_zram.conf def_bdsize=4.0 for 12 GB + 256 GB) and
# sets up /data/extm/extm_file. memory_extension_fix must force enable=0 in every
# build.prop that carries the key (or add it to product), keeping other props intact.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
SCRIPT_DIR="$repo/scripts"
export SCRIPT_DIR
# shellcheck source=../scripts/port_extras.sh
source "$repo/scripts/port_extras.sh"
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
export TARGET_DEVICE=marble
key=persist.miui.extm.enable

make_tree() { # root value-or-unset
    local root=$1 val=$2
    mkdir -p "$root/system/system" "$root/system_ext/etc" "$root/product/etc"
    printf 'ro.build.version.sdk=37\n' > "$root/system/system/build.prop"
    if [[ $val == unset ]]; then
        printf 'ro.product.product.device=marble\n' > "$root/product/etc/build.prop"
    else
        printf '%s=%s\nro.product.product.device=marble\n' "$key" "$val" > "$root/product/etc/build.prop"
    fi
    printf '%s=%s\npersist.miui.extm.version=3.0\n' "$key" "$val" > "$root/system_ext/etc/build.prop"
}

# A: donor enable=1 in both build.props -> both forced to 0, other props kept
make_tree "$work/a" 1
P_FS="$work/a" memory_extension_fix >"$work/a.out" 2>&1
check "product prop forced to 0" test "$(get_prop "$work/a/product/etc/build.prop" "$key")" = 0
check "system_ext prop forced to 0" test "$(get_prop "$work/a/system_ext/etc/build.prop" "$key")" = 0
check "product other props kept" grep -q '^ro.product.product.device=marble$' "$work/a/product/etc/build.prop"
check "system_ext version kept" test "$(get_prop "$work/a/system_ext/etc/build.prop" persist.miui.extm.version)" = 3.0
check "logs the change" grep -q 'disabled by default' "$work/a.out"

# B: key missing from product build.prop -> added as 0
make_tree "$work/b" unset
P_FS="$work/b" memory_extension_fix >"$work/b.out" 2>&1
check "missing key added as 0" test "$(get_prop "$work/b/product/etc/build.prop" "$key")" = 0
check "system_ext still forced to 0" test "$(get_prop "$work/b/system_ext/etc/build.prop" "$key")" = 0

# C: MEMORY_EXTENSION=off keeps the donor value
make_tree "$work/c" 1
P_FS="$work/c" MEMORY_EXTENSION=off memory_extension_fix >"$work/c.out" 2>&1
check "off keeps product 1" test "$(get_prop "$work/c/product/etc/build.prop" "$key")" = 1
check "off keeps system_ext 1" test "$(get_prop "$work/c/system_ext/etc/build.prop" "$key")" = 1
check "off logs the skip" grep -q 'kept' "$work/c.out"

# D: no product build.prop -> warn and leave everything untouched
mkdir -p "$work/d/system_ext/etc"
printf '%s=1\n' "$key" > "$work/d/system_ext/etc/build.prop"
P_FS="$work/d" memory_extension_fix >"$work/d.out" 2>&1
check "missing product prop warns" grep -q 'does not exist' "$work/d.out"
check "missing product leaves system_ext unchanged" test "$(get_prop "$work/d/system_ext/etc/build.prop" "$key")" = 1

# E: already 0 -> no duplicate line
make_tree "$work/e" 0
P_FS="$work/e" memory_extension_fix >"$work/e.out" 2>&1
check "already 0 stays 0" test "$(get_prop "$work/e/product/etc/build.prop" "$key")" = 0
check "no duplicate key in product" test "$(grep -c "^$key=" "$work/e/product/etc/build.prop")" -eq 1
check "no duplicate key in system_ext" test "$(grep -c "^$key=" "$work/e/system_ext/etc/build.prop")" -eq 1

exit "$fail"
