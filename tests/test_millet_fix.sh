#!/usr/bin/env bash
# Regression test for millet_fix (port_extras.sh).
#
# The marble base millet_core.ko registers netlink protocol 30 (verified on the
# device: socket(AF_NETLINK, SOCK_RAW, 30) works, 31 returns EPROTONOSUPPORT).
# The donor product/etc/build.prop sets ro.millet.netlink=31, so
# /system_ext/bin/millet_monitor fails to create the netlink socket and init
# restarts it every ~9s. The base zip is firmware-only (no product build.prop)
# and base vendor/odm carry no key, so millet_fix must fall back to 30 instead
# of keeping the donor value.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { # test-description command...
    local d=$1; shift
    if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi
}

eval "$(sed -n '/^get_prop()/,/^}/p' "$repo/scripts/port.sh")"
eval "$(sed -n '/^set_prop()/,/^}/p' "$repo/scripts/port.sh")"
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }
log()  { printf 'LOG %s\n' "$*"; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
# shellcheck source=../scripts/port_extras.sh
source "$repo/scripts/port_extras.sh"

fixture() { # root
    local r=$1
    mkdir -p "$r/system/system" "$r/system_ext/etc" "$r/product/etc" "$r/mi_ext/etc" \
             "$r/base/vendor" "$r/base/odm/etc"
    printf 'ro.build.version.sdk=37\n' > "$r/system/system/build.prop"
    printf 'ro.millet.netlink=31\nro.other=1\n' > "$r/system_ext/etc/build.prop"
    printf 'ro.millet.netlink=31\nro.product.keep=yes\npersist.sys.powmillet.enable=true\n' \
        > "$r/product/etc/build.prop"
    printf 'ro.millet.netlink=31\n' > "$r/mi_ext/etc/build.prop"
    printf 'ro.vendor.keep=1\n' > "$r/base/vendor/build.prop"
    printf 'ro.odm.keep=1\n' > "$r/base/odm/etc/build.prop"
}

run_fix() { # root log [mode]
    local root=$1 logf=$2 mode=${3:-true}
    (
        set -u
        # shellcheck disable=SC2034  # consumed by millet_fix() from port_extras.sh
        P_FS="$root"
        # shellcheck disable=SC2034  # consumed by millet_fix() from port_extras.sh
        B_FS="$root/base"
        # shellcheck disable=SC2034  # consumed by millet_fix() from port_extras.sh
        WORK="$work/work"
        # shellcheck disable=SC2034  # consumed by millet_fix() from port_extras.sh
        MILLET_FIX=$mode
        mkdir -p "$WORK"
        millet_fix
    ) > "$logf" 2>&1
}

# A: firmware-only base (no base product build.prop, no key in vendor/odm):
# fall back to marble kernel value 30 and drop donor copies from other partitions.
a="$work/a"
fixture "$a"
run_fix "$a" "$work/a.log"
check "no base key: product ro.millet.netlink=30" \
    test "$(get_prop "$a/product/etc/build.prop" ro.millet.netlink)" = 30
check "no base key: unrelated product prop kept" \
    grep -qx 'ro.product.keep=yes' "$a/product/etc/build.prop"
check "no base key: system_ext donor copy removed" \
    bash -c "! grep -q '^ro.millet.netlink=' '$a/system_ext/etc/build.prop'"
check "no base key: mi_ext donor copy removed" \
    bash -c "! grep -q '^ro.millet.netlink=' '$a/mi_ext/etc/build.prop'"
check "no base key: fallback logged" grep -q 'using marble kernel value 30' "$work/a.log"
check "no base key: donor old value logged" grep -q 'donor: 31' "$work/a.log"
check "no base key: product has one key" \
    test "$(grep -c '^ro.millet.netlink=' "$a/product/etc/build.prop")" = 1

# B: base product build.prop carries the value -> honored, donor 31 replaced.
b="$work/b"
fixture "$b"
mkdir -p "$b/base/product/etc"
printf 'ro.millet.netlink=30\n' > "$b/base/product/etc/build.prop"
run_fix "$b" "$work/b.log"
check "base key: product ro.millet.netlink=30" \
    test "$(get_prop "$b/product/etc/build.prop" ro.millet.netlink)" = 30
check "base key: source logged from base product" grep -q 'from base product/etc/build.prop' "$work/b.log"

# C: existing port product prop without the key -> appended, other lines kept.
c="$work/c"
fixture "$c"
printf 'ro.product.keep=yes\n' > "$c/product/etc/build.prop"
run_fix "$c" "$work/c.log"
check "missing product key: added 30" \
    test "$(get_prop "$c/product/etc/build.prop" ro.millet.netlink)" = 30
check "missing product key: other line kept" \
    grep -qx 'ro.product.keep=yes' "$c/product/etc/build.prop"

# D: disabled -> everything untouched.
d="$work/d"
fixture "$d"
cp "$d/product/etc/build.prop" "$work/d.before"
run_fix "$d" "$work/d.log" false
check "MILLET_FIX=false: disabled" grep -q 'Millet: disabled' "$work/d.log"
check "MILLET_FIX=false: product unchanged" cmp -s "$work/d.before" "$d/product/etc/build.prop"

# Wiring: port.sh calls millet_fix and the workflow keeps it enabled.
check "port.sh calls millet_fix" grep -q '^[[:space:]]*millet_fix$' "$repo/scripts/port.sh"
check "workflow sets MILLET_FIX=true" grep -q 'MILLET_FIX: "true"' "$repo/.github/workflows/port-hyperos.yml"

exit "$fail"
