#!/usr/bin/env bash
# Regression test for KernelSU allow_shell (issue #4).
#
# When both include_kernelsu and debug_adb are true, ksud boot-patch must be
# called with --allow-shell so adb shell (UID 2000) is allowed to get root
# without granting Shell in the KernelSU manager. With debug_adb off the flag
# must not be passed, and without KernelSU ksud must not be called at all.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

# shellcheck source=../scripts/kernel_installer.sh
source "$repo/scripts/kernel_installer.sh"
log()  { :; }
ok()   { printf 'OK %s\n' "$*"; }
die()  { printf 'DIE %s\n' "$*" >&2; exit 1; }
is_true() { [[ ${1,,} == true || $1 == 1 || ${1,,} == yes ]]; }

mock="$work/ksud"
cat > "$mock" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > "$KS_ARGS_LOG"
out=.
name=
while (($#)); do
    case $1 in
        -o) out=$2; shift ;;
        --out-name) name=$2; shift ;;
    esac
    shift
done
printf 'patched' > "$out/$name"
EOF
chmod +x "$mock"
export KS_ARGS_LOG="$work/args"
mkdir -p "$work/work"
# shellcheck disable=SC2034  # read by kernel_patch_boot_lkm from kernel_installer.sh
WORK="$work/work"
# shellcheck disable=SC2034  # read by kernel_patch_boot_lkm from kernel_installer.sh
KERNELSU_KSKUD="$mock"

: > "$work/in.img"

run_patch() { # label include_kernelsu debug_adb
    rm -f "$KS_ARGS_LOG" "$work/out/$3.img"
    mkdir -p "$work/out"
    INCLUDE_KERNELSU="$2" DEBUG_ADB="$3" kernel_patch_boot_lkm "$work/in.img" "$work/out/$3.img" \
        >"$work/$1.out" 2>&1
}

# A: include_kernelsu=true + debug_adb=true -> --allow-shell is passed
run_patch a true true
check "debug_adb true passes --allow-shell" grep -qx -- '--allow-shell' "$KS_ARGS_LOG"
check "debug_adb true still passes boot-patch" grep -qx -- 'boot-patch' "$KS_ARGS_LOG"
check "debug_adb true writes patched boot" test -s "$work/out/true.img"
check "debug_adb true logs allow_shell" grep -q 'allow_shell=1' "$work/a.out"

# B: include_kernelsu=true + debug_adb=false -> no --allow-shell
run_patch b true false
check "debug_adb false omits --allow-shell" bash -c '! grep -qx -- --allow-shell "$1"' _ "$KS_ARGS_LOG"
check "debug_adb false still patches boot" test -s "$work/out/false.img"

# C: include_kernelsu=false + debug_adb=true -> ksud is not called
rm -f "$KS_ARGS_LOG" "$work/out/off.img"
INCLUDE_KERNELSU=false DEBUG_ADB=true kernel_patch_boot_lkm "$work/in.img" "$work/out/off.img" \
    >"$work/c.out" 2>&1
check "include_kernelsu false skips ksud" test ! -e "$KS_ARGS_LOG"
check "include_kernelsu false creates no patch output" test ! -e "$work/out/off.img"

exit "$fail"
