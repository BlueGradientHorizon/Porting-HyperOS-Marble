#!/usr/bin/env bash
# Regression test for privacy_display_fix (port_extras.sh).
#
# A donor from a device with a hardware privacy display sets
# ro.sf.support_privacy_shield=true in product/etc/build.prop. Android 17 Settings
# (PrivacyDisplayPreferenceController) and SecurityCenter read that prop as the
# hardware gate, so on marble (no privacy display panel) the "Xiaomi Privacy
# Display" entry in Privacy & protection still appears. PRIVACY_DISPLAY_FIX=auto
# must force the prop to false for marble only and keep other props intact.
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

key=ro.sf.support_privacy_shield

make_tree() { # root value-or-unset
    local root=$1 val=$2
    mkdir -p "$root/system/system" "$root/system_ext/etc" "$root/product/etc" "$root/mi_ext/etc"
    if [[ $val == unset ]]; then
        printf 'ro.product.product.device=marble\n' > "$root/product/etc/build.prop"
    else
        printf '%s=%s\nro.product.product.device=marble\n' "$key" "$val" > "$root/product/etc/build.prop"
    fi
    printf 'ro.system_ext.test=1\n' > "$root/system_ext/etc/build.prop"
    printf 'ro.mi_ext.test=1\n' > "$root/mi_ext/etc/build.prop"
}

# A: donor true in product -> forced false, other props kept
make_tree "$work/a" true
P_FS="$work/a" PRIVACY_DISPLAY_FIX=auto privacy_display_fix >"$work/a.out" 2>&1
check "product prop forced to false" test "$(get_prop "$work/a/product/etc/build.prop" "$key")" = false
check "product other props kept" grep -q '^ro.product.product.device=marble$' "$work/a/product/etc/build.prop"
check "logs the change" grep -q "$key=true -> false" "$work/a.out"

# B: stale true in another partition is normalised too
make_tree "$work/b" true
printf '%s=true\nro.system_ext.test=1\n' "$key" > "$work/b/system_ext/etc/build.prop"
P_FS="$work/b" PRIVACY_DISPLAY_FIX=auto privacy_display_fix >"$work/b.out" 2>&1
check "product prop forced to false" test "$(get_prop "$work/b/product/etc/build.prop" "$key")" = false
check "system_ext prop forced to false" test "$(get_prop "$work/b/system_ext/etc/build.prop" "$key")" = false
check "system_ext other props kept" grep -q '^ro.system_ext.test=1$' "$work/b/system_ext/etc/build.prop"

# C: disabled keeps the donor value
make_tree "$work/c" true
P_FS="$work/c" PRIVACY_DISPLAY_FIX=false privacy_display_fix >"$work/c.out" 2>&1
check "disabled keeps true" test "$(get_prop "$work/c/product/etc/build.prop" "$key")" = true
check "disabled logs the skip" grep -q 'disabled' "$work/c.out"

# D: another target device -> auto does nothing
make_tree "$work/d" true
P_FS="$work/d" TARGET_DEVICE=moon PRIVACY_DISPLAY_FIX=auto privacy_display_fix >"$work/d.out" 2>&1
check "other device keeps true" test "$(get_prop "$work/d/product/etc/build.prop" "$key")" = true
check "other device logs the skip" grep -q 'only applies to marble' "$work/d.out"

# E: donor without the prop -> untouched, logged
make_tree "$work/e" unset
P_FS="$work/e" PRIVACY_DISPLAY_FIX=auto privacy_display_fix >"$work/e.out" 2>&1
check "unset prop is not added" bash -c "! grep -q '$key' '$work/e/product/etc/build.prop'"
check "unset prop logged" grep -q 'not enabled in the port build.prop files' "$work/e.out"

# F: already false -> no duplicate line
make_tree "$work/f" false
P_FS="$work/f" PRIVACY_DISPLAY_FIX=auto privacy_display_fix >"$work/f.out" 2>&1
check "already false stays false" test "$(get_prop "$work/f/product/etc/build.prop" "$key")" = false
check "no duplicate key" test "$(grep -c "^$key=" "$work/f/product/etc/build.prop")" -eq 1

# G: true forces the change on another target device
make_tree "$work/g" true
P_FS="$work/g" TARGET_DEVICE=moon PRIVACY_DISPLAY_FIX=true privacy_display_fix >"$work/g.out" 2>&1
check "forced mode changes another device" test "$(get_prop "$work/g/product/etc/build.prop" "$key")" = false

exit "$fail"
