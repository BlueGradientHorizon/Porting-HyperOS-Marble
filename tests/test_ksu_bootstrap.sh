#!/usr/bin/env bash
# Regression test for the KernelSU ksud bootstrap (issue #4).
#
# The manager app normally creates /data/adb/ksud on first launch. Baking the
# official device ksud into /system/bin and copying it on post-fs-data (before
# KernelSU's appended init.rc action) makes `su` with allow_shell=1 and the
# KernelSU post-fs-data hooks work from the first boot without the manager.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

# shellcheck source=../scripts/kernel_installer.sh
source "$repo/scripts/kernel_installer.sh"
# shellcheck disable=SC2034  # read by kernel_install_ksud_bootstrap from kernel_installer.sh
SCRIPT_DIR="$repo/scripts"
WORK="$work/work"
log()  { :; }
ok()   { printf 'OK %s\n' "$*"; }
warn() { printf 'WARN %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*" >&2; exit 1; }
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }

make_root() { # dir
    local root=$1
    mkdir -p "$root/config" "$root/system/system/bin" \
        "$root/system/system/etc/init/hw"
    printf 'on post-fs-data\n    start logd\n' > "$root/system/system/etc/init/hw/init.rc"
    cat > "$root/config/system_fs_config" <<'EOF'
/ 0 0 0755
system/system/bin/sh 0 2000 0755
system/system/etc/init/hw/init.rc 0 0 0644
EOF
    cat > "$root/config/system_file_contexts" <<'EOF'
/ u:object_r:rootfs:s0
/system u:object_r:rootfs:s0
/system/system/bin/sh u:object_r:shell_exec:s0
/system/system/etc/init/hw/init.rc u:object_r:system_file:s0
EOF
}

fake="$work/ksud"
printf '#!/bin/sh\n' > "$fake"
chmod +x "$fake"
export KERNELSU_KSKUD_ANDROID="$fake"
mkdir -p "$WORK"

# A: install bootstrap files + config entries, import line at the end of init.rc
root="$work/a"
make_root "$root"
P_FS="$root" INCLUDE_KERNELSU=true kernel_install_ksud_bootstrap >"$work/a.out" 2>&1
check "ksud binary is baked into system/bin" test -x "$root/system/system/bin/ksud"
check "bootstrap script is baked into system/bin" test -x "$root/system/system/bin/ksu-bootstrap.sh"
check "bootstrap rc is installed" test -f "$root/system/system/etc/init/ksu-bootstrap.rc"
check "bootstrap rc execs the script via ksud domain" \
    grep -qxF '    exec u:r:ksu:s0 root -- /system/bin/sh /system/bin/ksu-bootstrap.sh' \
    "$root/system/system/etc/init/ksu-bootstrap.rc"
check "bootstrap rc is triggered on post-fs-data" \
    grep -qxF 'on post-fs-data' "$root/system/system/etc/init/ksu-bootstrap.rc"
check "init.rc imports the bootstrap rc" \
    grep -qxF 'import /system/etc/init/ksu-bootstrap.rc' "$root/system/system/etc/init/hw/init.rc"
check "bootstrap script copies ksud to /data/adb/ksud" \
    grep -qF 'cp -f "$src" "$tmp"' "$root/system/system/bin/ksu-bootstrap.sh"
check "bootstrap script labels ksud as ksu_file" \
    grep -qF 'chcon u:object_r:ksu_file:s0' "$root/system/system/bin/ksu-bootstrap.sh"
check "ksud fs_config entry added" \
    grep -qx 'system/system/bin/ksud 0 0 0755' "$root/config/system_fs_config"
check "script fs_config entry added" \
    grep -qx 'system/system/bin/ksu-bootstrap.sh 0 0 0755' "$root/config/system_fs_config"
check "rc fs_config entry added" \
    grep -qx 'system/system/etc/init/ksu-bootstrap.rc 0 0 0644' "$root/config/system_fs_config"
check "ksud file_contexts entry added" \
    grep -qxF '/system/system/bin/ksud u:object_r:system_file:s0' "$root/config/system_file_contexts"
check "script file_contexts entry added" \
    grep -qxF '/system/system/bin/ksu-bootstrap\.sh u:object_r:system_file:s0' "$root/config/system_file_contexts"
check "rc file_contexts entry added" \
    grep -qxF '/system/system/etc/init/ksu-bootstrap\.rc u:object_r:system_file:s0' "$root/config/system_file_contexts"
check "bootstrap logs success" grep -q 'device ksud bootstrap installed' "$work/a.out"

# B: running again is idempotent (no duplicate import/config entries)
P_FS="$root" INCLUDE_KERNELSU=true kernel_install_ksud_bootstrap >>"$work/a.out" 2>&1
check "init.rc import not duplicated" \
    test "$(grep -cF 'import /system/etc/init/ksu-bootstrap.rc' "$root/system/system/etc/init/hw/init.rc")" = 1
check "fs_config entries not duplicated" \
    test "$(grep -c '^system/system/bin/ksud ' "$root/config/system_fs_config")" = 1
check "file_contexts entries not duplicated" \
    test "$(grep -cF '/system/system/bin/ksud ' "$root/config/system_file_contexts")" = 1

# C: include_kernelsu=false leaves the system tree/config untouched
root_off="$work/off"
make_root "$root_off"
cp -a "$root_off/system/system/etc/init/hw/init.rc" "$work/off_initrc.before"
P_FS="$root_off" INCLUDE_KERNELSU=false kernel_install_ksud_bootstrap >"$work/c.out" 2>&1
check "disabled bootstrap adds no ksud" test ! -e "$root_off/system/system/bin/ksud"
check "disabled bootstrap leaves init.rc untouched" \
    cmp -s "$work/off_initrc.before" "$root_off/system/system/etc/init/hw/init.rc"

# D: flat extraction layout (system/bin instead of system/system/bin) also works
root_flat="$work/flat"
mkdir -p "$root_flat/config" "$root_flat/system/bin" "$root_flat/system/etc/init/hw"
printf 'on post-fs-data\n' > "$root_flat/system/etc/init/hw/init.rc"
printf '/ 0 0 0755\n' > "$root_flat/config/system_fs_config"
printf '/ u:object_r:rootfs:s0\n' > "$root_flat/config/system_file_contexts"
P_FS="$root_flat" INCLUDE_KERNELSU=true kernel_install_ksud_bootstrap >"$work/d.out" 2>&1
check "flat layout installs ksud" test -x "$root_flat/system/bin/ksud"
check "flat layout config key" grep -qx 'system/bin/ksud 0 0 0755' "$root_flat/config/system_fs_config"

exit "$fail"
