#!/usr/bin/env bash
# shellcheck disable=SC2034  # KERNEL_* state is read by port.sh
# =============================================================================
#  Melt-like AnyKernel3 installer integration for port.sh
#
#  MELT_URL points to an installer zip (default: Melt-marble-v5.3-multi.zip
#  release asset; any direct HTTP(S) URL or local path works).
#  Expected layout (Melt-marble-*-multi.zip / Glow-Kernel-*.zip):
#    anykernel.sh        SHA1_STOCK for Image.7z (legacy SHA1_KSU/ksu.p ignored)
#    Image.7z            -> Image (stock/unpatched kernel)
#    _modules_hyperos.7z -> _vendor_boot_modules, _vendor_dlkm_modules, _alt
#    _dtb.7z             -> dtb (vendor_boot) + dtbo-0.img / dtbo-1.img
#
#  The port replaces boot.img's kernel with Image, the vendor_boot ramdisk
#  lib/modules with _vendor_boot_modules, vendor_boot's dtb and dtbo with the
#  installer's dtb/dtbo, and vendor_dlkm's lib/modules with _vendor_dlkm_modules
#  (including the module loader metadata).
#
#  KernelSU is installed in the supported LKM mode: the official host ksud
#  boot-patch tool injects kernelsu.ko + ksuinit into the boot.img ramdisk
#  (legacy GKI bs_patches/ksu.p is not used).
# =============================================================================

KERNEL_MODULES_DIR=""
KERNEL_DTB_DIR=""
KERNEL_IMAGE_FILE=""
KERNEL_SHA1_STOCK=""
KERNELSU_RELEASE=${KERNELSU_RELEASE:-v3.3.2}
KERNELSU_LKM_KMI=${KERNELSU_LKM_KMI:-android12-5.10}
KERNELSU_KSKUD=${KERNELSU_KSKUD:-}
KERNELSU_KSKUD_ANDROID=${KERNELSU_KSKUD_ANDROID:-}

kernel_enabled() { [[ -n ${MELT_URL:-} ]]; }

kernel_sevenzip() {
    local c
    for c in 7z 7za 7zz 7zr; do
        if command -v "$c" >/dev/null 2>&1; then
            command -v "$c"
            return 0
        fi
    done
    return 1
}

# KernelSU LKM mode: the official Linux ksud binary embeds the matching
# kernelsu.ko and ksuinit for each KMI. It patches boot.img ramdisk only and
# leaves the kernel Image untouched (no legacy GKI bs_patches/ksu.p patching).
kernel_ensure_kernelsu_ksud() {
    is_true "$INCLUDE_KERNELSU" || return 0
    if [[ -n $KERNELSU_KSKUD && -x $KERNELSU_KSKUD ]]; then return 0; fi
    local base="${KERNELSU_RELEASE_URL:-https://github.com/tiann/KernelSU/releases/download/$KERNELSU_RELEASE}"
    local bin
    log "kernel: downloading ksud ${KERNELSU_RELEASE} (KernelSU LKM host tool)"
    bin=$(fetch "${KERNELSU_KSKUD_URL:-$base/ksud-x86_64-unknown-linux-musl}" \
        "$WORK/dl/kernelsu" ksud) || die "kernelsu: cannot fetch ksud ${KERNELSU_RELEASE}"
    [[ -f $bin ]] || die "kernelsu: ksud download failed"
    chmod +x "$bin"
    if ! "$bin" supported-kmis 2>/dev/null | grep -qx "aarch64/${KERNELSU_LKM_KMI}"; then
        die "kernelsu: ksud ${KERNELSU_RELEASE} has no aarch64/${KERNELSU_LKM_KMI} LKM"
    fi
    KERNELSU_KSKUD=$bin
    ok "kernelsu: ksud ready (${KERNELSU_RELEASE}, KMI aarch64/${KERNELSU_LKM_KMI})"
}

# Device (aarch64 Android) ksud binary for the system bootstrap. The manager
# app normally installs /data/adb/ksud on first launch; baking it into /system
# and copying it on post-fs-data makes `su` (allow_shell) and KernelSU module
# hooks work from the first boot after a data wipe, without the manager.
kernel_ensure_kernelsu_kskud_android() {
    is_true "$INCLUDE_KERNELSU" || return 0
    if [[ -n $KERNELSU_KSKUD_ANDROID && -x $KERNELSU_KSKUD_ANDROID ]]; then return 0; fi
    local base="${KERNELSU_RELEASE_URL:-https://github.com/tiann/KernelSU/releases/download/$KERNELSU_RELEASE}"
    local bin
    log "kernel: downloading device ksud ${KERNELSU_RELEASE} (KernelSU bootstrap)"
    bin=$(fetch "${KERNELSU_KSKUD_ANDROID_URL:-$base/ksud-aarch64-linux-android}" \
        "$WORK/dl/kernelsu" ksud-android) || die "kernelsu: cannot fetch device ksud ${KERNELSU_RELEASE}"
    [[ -f $bin ]] || die "kernelsu: device ksud download failed"
    if ! python3 - "$bin" <<'PY'
import sys
data = open(sys.argv[1], "rb").read(20)
ok = (len(data) >= 20 and data[:4] == b"\x7fELF" and data[4] == 2
      and data[5] == 1 and int.from_bytes(data[18:20], "little") == 183)
sys.exit(0 if ok else 1)
PY
    then
        die "kernelsu: downloaded device ksud is not an aarch64 ELF"
    fi
    chmod +x "$bin"
    KERNELSU_KSKUD_ANDROID=$bin
    ok "kernelsu: device ksud ready (${KERNELSU_RELEASE}, aarch64)"
}

kernel_install_ksud_bootstrap() {
    is_true "$INCLUDE_KERNELSU" || return 0
    kernel_ensure_kernelsu_kskud_android
    local ksud=$KERNELSU_KSKUD_ANDROID sys="$P_FS/system/system"
    if [[ ! -d $sys/bin || ! -d $sys/etc/init/hw ]]; then
        if [[ -d $P_FS/system/bin && -d $P_FS/system/etc/init/hw ]]; then sys="$P_FS/system"; fi
    fi
    local initrc="$sys/etc/init/hw/init.rc" rc_import="import /system/etc/init/ksu-bootstrap.rc"
    local f logf="$WORK/ksu_bootstrap_config.log"
    [[ -n $ksud && -f $ksud ]] || die "kernelsu: device ksud is not prepared (kernel_ensure_kernelsu_kskud_android was not called?)"
    for f in "$sys/bin" "$sys/etc/init/hw"; do
        [[ -d $f ]] || die "kernelsu: system tree has no ${f#"$P_FS"/}; cannot install ksud bootstrap"
    done
    [[ -f $initrc ]] || die "kernelsu: system tree has no ${initrc#"$P_FS"/}; cannot import ksud bootstrap rc"
    mkdir -p "$sys/etc/init"
    cp -f "$ksud" "$sys/bin/ksud"
    chmod 0755 "$sys/bin/ksud"
    cp -f "$SCRIPT_DIR/ksu_bootstrap.sh" "$sys/bin/ksu-bootstrap.sh"
    chmod 0755 "$sys/bin/ksu-bootstrap.sh"
    cat > "$sys/etc/init/ksu-bootstrap.rc" <<'EOF'
# Bootstrap /data/adb/ksud after a data wipe (issue #4). init.rc imports this
# file before the post-fs-data action KernelSU appends at EOF of init.rc, so
# /data/adb/ksud exists when KernelSU runs `ksud post-fs-data`.
on post-fs-data
    exec u:r:ksu:s0 root -- /system/bin/sh /system/bin/ksu-bootstrap.sh
EOF
    chmod 0644 "$sys/etc/init/ksu-bootstrap.rc"
    if ! grep -qxF "$rc_import" "$initrc"; then
        if [[ -s $initrc && -n $(tail -c1 "$initrc") ]]; then printf '\n' >> "$initrc"; fi
        printf '%s\n' "$rc_import" >> "$initrc"
    fi
    if ! python3 "$SCRIPT_DIR/ksu_bootstrap_config.py" "$P_FS" > "$logf" 2>&1; then
        cat "$logf" >&2
        die "kernelsu: cannot add fs_config/file_contexts entries for the ksud bootstrap"
    fi
    ok "kernelsu: device ksud bootstrap installed (system/bin/ksud + initrc -> /data/adb/ksud)"
}

kernel_patch_boot_lkm() { # in_boot.img out_boot.img
    is_true "$INCLUDE_KERNELSU" || return 0
    local in=$1 out=$2 outdir outname log="$WORK/kernelsu_boot_patch.log"
    local args
    [[ -n ${KERNELSU_KSKUD:-} && -x $KERNELSU_KSKUD ]] \
        || die "kernelsu: ksud is not prepared (kernel_ensure_kernelsu_ksud was not called?)"
    outdir=$(dirname "$out")
    outname=$(basename "$out")
    args=(-b "$in" -o "$outdir" --out-name "$outname" --arch aarch64 --kmi "$KERNELSU_LKM_KMI")
    if is_true "$DEBUG_ADB"; then
        args+=(--allow-shell)
    fi
    mkdir -p "$outdir"
    rm -f "$out"
    if ! "$KERNELSU_KSKUD" boot-patch "${args[@]}" > "$log" 2>&1; then
        tail -n 30 "$log" >&2 || true
        die "kernelsu: ksud boot-patch failed for $in"
    fi
    [[ -s $out ]] || die "kernelsu: ksud boot-patch did not create $out"
    local shell_note=""
    if is_true "$DEBUG_ADB"; then shell_note=", allow_shell=1 (debug_adb)"; fi
    ok "kernelsu: LKM injected into boot.img ramdisk (ksud ${KERNELSU_RELEASE}, KMI aarch64/${KERNELSU_LKM_KMI}${shell_note})"
}

kernel_anykernel_sha1() { # anykernel.sh KEY
    sed -n "s/^$2=[\"']*\([0-9a-fA-F]\{40\}\).*/\1/p" "$1" | tail -n1
}

# HyperOS defaults of the Melt AnyKernel3 installer (non-interactive):
# - battery charger module variant matching the base modem adsp2 firmware
# - Xiaomi MI zram/zsmalloc modules (AK3 "Use open source zram" = No default)
# - fix_battery_usage=y when the QTI health HAL service is present
kernel_adapt_modules() {
    local vb="$KERNEL_MODULES_DIR/_vendor_boot_modules"
    local dl="$KERNEL_MODULES_DIR/_vendor_dlkm_modules"
    local alt="$KERNEL_MODULES_DIR/_alt"
    [[ -d $vb && -d $dl ]] || die "kernel: _modules_hyperos.7z has no _vendor_boot_modules/_vendor_dlkm_modules"

    local charger=""
    if [[ -f $B_IMG/modem.img ]]; then
        if grep -aq 'audiostatus' "$B_IMG/modem.img"; then
            charger=NEW-qti_battery_charger_main.ko
            if grep -aq 'max_life_vol' "$B_IMG/modem.img"; then
                charger=NEW2-qti_battery_charger_main.ko
            fi
        fi
    fi
    if [[ -n $charger ]]; then
        if [[ -f $alt/$charger ]]; then
            cp -f "$alt/$charger" "$vb/qti_battery_charger_main.ko"
            cp -f "$alt/$charger" "$dl/qti_battery_charger_main.ko"
            ok "kernel: base modem has newer adsp2 -> $charger (vendor_boot + vendor_dlkm)"
        else
            warn "kernel: base modem needs $charger but _alt/$charger is missing; stock charger module kept"
        fi
    else
        log "kernel: base modem has stock adsp2 -> stock qti_battery_charger_main.ko from Melt modules"
    fi

    if [[ -f $alt/MI-zram.ko && -f $alt/MI-zsmalloc.ko ]]; then
        cp -f "$alt/MI-zram.ko" "$vb/zram.ko"
        cp -f "$alt/MI-zram.ko" "$dl/zram.ko"
        cp -f "$alt/MI-zsmalloc.ko" "$vb/zsmalloc.ko"
        cp -f "$alt/MI-zsmalloc.ko" "$dl/zsmalloc.ko"
        ok "kernel: MI-zram/MI-zsmalloc modules selected (HyperOS default)"
    else
        warn "kernel: _alt/MI-zram.ko or _alt/MI-zsmalloc.ko missing; keeping the Melt zram modules"
    fi

    local opt="$dl/modules.options"
    if [[ -f $B_FS/vendor/bin/hw/android.hardware.health-service.qti ]]; then
        [[ -f $opt ]] || : > "$opt"
        if ! grep -q 'fix_battery_usage=y' "$opt"; then
            if [[ -s $opt && -n $(tail -c1 "$opt") ]]; then printf '\n' >> "$opt"; fi
            printf 'options qti_battery_charger_main fix_battery_usage=y\n' >> "$opt"
            ok "kernel: qti_battery_charger_main fix_battery_usage=y added (QTI health HAL present)"
        fi
    fi

    local f mod
    for f in modules.load modules.load.recovery modules.blocklist modules.alias modules.dep modules.softdep; do
        [[ -f $vb/$f ]] || die "kernel: Melt vendor_boot metadata missing: _vendor_boot_modules/$f"
    done
    for f in modules.load modules.blocklist modules.options modules.alias modules.dep modules.softdep; do
        [[ -f $dl/$f ]] || die "kernel: Melt vendor_dlkm metadata missing: _vendor_dlkm_modules/$f"
    done
    while IFS= read -r mod; do
        [[ -z $mod || $mod == \#* ]] && continue
        [[ -f $vb/$mod ]] || die "kernel: _vendor_boot_modules/modules.load lists $mod, but it is missing"
    done < "$vb/modules.load"
    while IFS= read -r mod; do
        [[ -z $mod || $mod == \#* ]] && continue
        [[ -f $vb/$mod ]] || die "kernel: _vendor_boot_modules/modules.load.recovery lists $mod, but it is missing"
    done < "$vb/modules.load.recovery"
    while IFS= read -r mod; do
        [[ -z $mod || $mod == \#* ]] && continue
        [[ -f $dl/$mod ]] || die "kernel: _vendor_dlkm_modules/modules.load lists $mod, but it is missing"
    done < "$dl/modules.load"
}

kernel_prepare() {
    if ! kernel_enabled; then
        log "kernel: MELT_URL is empty -> stock marble kernel and base modules are kept"
        return 0
    fi
    local archive dir sevenzip got magic
    archive=$(fetch "$MELT_URL" "$WORK/dl" kernel_installer.zip)
    magic=$(head -c 4 "$archive" | od -An -tx1 | tr -d ' \n')
    if [[ $magic != 504b0304 ]]; then
        die "kernel: MELT_URL is not a ZIP archive. Expected a Melt-like AnyKernel3 installer zip (e.g. Melt-marble-*-multi.zip), not a boot.img: $MELT_URL"
    fi
    dir="$WORK/kernel_ak3"
    rm -rf "$dir"; mkdir -p "$dir"
    if ! unzip -q "$archive" -d "$dir" > "$WORK/kernel_unzip.log" 2>&1; then
        tail -n 20 "$WORK/kernel_unzip.log" >&2 || true
        die "kernel: cannot unpack the installer archive: $MELT_URL"
    fi
    [[ -f $dir/anykernel.sh ]] || die "kernel: installer has no anykernel.sh -> expected a Melt-like AnyKernel3 installer"
    [[ -f $dir/Image.7z ]] || die "kernel: installer has no Image.7z -> expected a Melt-like AnyKernel3 installer"
    [[ -f $dir/_modules_hyperos.7z ]] || die "kernel: installer has no _modules_hyperos.7z -> expected a Melt-like AnyKernel3 installer"
    [[ -f $dir/_dtb.7z ]] || die "kernel: installer has no _dtb.7z -> expected a Melt-like AnyKernel3 installer"

    KERNEL_SHA1_STOCK=$(kernel_anykernel_sha1 "$dir/anykernel.sh" SHA1_STOCK)
    [[ ${KERNEL_SHA1_STOCK,,} =~ ^[0-9a-f]{40}$ ]] || die "kernel: cannot read SHA1_STOCK from anykernel.sh (not a Melt-like installer)"
    sevenzip=$(kernel_sevenzip) || die "kernel: 7z is required to unpack Image.7z/_modules_hyperos.7z"

    mkdir -p "$dir/image" "$dir/modules" "$dir/dtb"
    if ! "$sevenzip" x -y -o"$dir/image" "$dir/Image.7z" > "$dir/7z_image.log" 2>&1; then
        tail -n 20 "$dir/7z_image.log" >&2 || true
        die "kernel: failed to unpack Image.7z"
    fi
    [[ -f $dir/image/Image ]] || die "kernel: Image.7z does not contain Image"
    got=$(sha1sum "$dir/image/Image" | awk '{print $1}')
    [[ ${got,,} == "${KERNEL_SHA1_STOCK,,}" ]] || die "kernel: stock Image SHA1 mismatch (expected ${KERNEL_SHA1_STOCK}, got ${got}): damaged or unexpected installer"

    local image="$dir/image/Image"
    KERNEL_IMAGE_FILE=$image
    if is_true "$INCLUDE_KERNELSU"; then
        kernel_ensure_kernelsu_ksud
        ok "kernel: stock Image ready (SHA1 ${KERNEL_SHA1_STOCK}); KernelSU LKM will be injected into boot.img ramdisk"
    else
        ok "kernel: stock Image ready (no KernelSU, SHA1 ${KERNEL_SHA1_STOCK})"
    fi

    if ! "$sevenzip" x -y -o"$dir/modules" "$dir/_modules_hyperos.7z" > "$dir/7z_modules.log" 2>&1; then
        tail -n 20 "$dir/7z_modules.log" >&2 || true
        die "kernel: failed to unpack _modules_hyperos.7z"
    fi
    KERNEL_MODULES_DIR="$dir/modules"
    [[ -d $dir/modules/_vendor_boot_modules && -d $dir/modules/_vendor_dlkm_modules ]] \
        || die "kernel: _modules_hyperos.7z has no _vendor_boot_modules/_vendor_dlkm_modules"
    kernel_adapt_modules
    local vbko dlko
    vbko=$(find "$KERNEL_MODULES_DIR/_vendor_boot_modules" -maxdepth 1 -type f -name '*.ko' | wc -l)
    dlko=$(find "$KERNEL_MODULES_DIR/_vendor_dlkm_modules" -maxdepth 1 -type f -name '*.ko' | wc -l)
    ok "kernel: Melt modules unpacked (vendor_boot: $vbko .ko, vendor_dlkm: $dlko .ko)"

    if ! "$sevenzip" x -y -o"$dir/dtb" "$dir/_dtb.7z" > "$dir/7z_dtb.log" 2>&1; then
        tail -n 20 "$dir/7z_dtb.log" >&2 || true
        die "kernel: failed to unpack _dtb.7z"
    fi
    [[ -f $dir/dtb/dtb ]] || die "kernel: _dtb.7z has no dtb"
    [[ -f $dir/dtb/dtbo-0.img && -f $dir/dtb/dtbo-1.img ]] || die "kernel: _dtb.7z has no dtbo-0.img/dtbo-1.img"
    KERNEL_DTB_DIR="$dir/dtb"
    kernel_install_dtbo
    ok "kernel: installer dtb ready (vendor_boot dtb replacement will be applied at vendor_boot repack)"
    kernel_install_ksud_bootstrap
}

# Replace the dtbo partition image with the installer's variant matching the
# base display HAL, same choice as anykernel.sh: Xiaomi display HAL -> dtbo-0,
# OSS / non-Xiaomi display HAL -> dtbo-1.
kernel_install_dtbo() {
    local disp="$B_FS/vendor/bin/hw/vendor.qti.hardware.display.composer-service"
    local chosen desc src dst="$B_IMG/dtbo.img"
    if [[ -f $disp ]] && grep -aqi 'xiaomi' "$disp"; then
        chosen=dtbo-0.img
        desc="Xiaomi display HAL"
    else
        chosen=dtbo-1.img
        desc="non-Xiaomi/OSS display HAL"
    fi
    src="$KERNEL_DTB_DIR/$chosen"
    [[ -f $src ]] || die "kernel: installer _dtb.7z has no $chosen"
    cp -f "$src" "$dst"
    ok "dtbo: replaced with $chosen from installer ($desc, $(( $(stat -c%s "$dst") / 1048576 )) MB)"
}

kernel_copy_gpu_pwrlevels_conf() { # old Ukee dtb, new dtb (modified in place)
    local orig=$1 new=$2
    local kgsl="/soc/qcom,kgsl-3d0@3d00000"
    local pwr="/soc/qcom,kgsl-3d0@3d00000/qcom,gpu-pwrlevels"
    local node node_list reg gpu_freq bus_freq bus_min bus_max level cx_level acd_level initial
    node_list=$(fdtget -l "$new" "$pwr") || die "kernel: installer dtb has no GPU pwrlevels node"
    while IFS= read -r node; do
        [[ -n $node ]] || continue
        fdtput -r "$new" "$pwr/$node" || die "kernel: fdtput failed to remove $pwr/$node"
    done <<< "$node_list"
    node_list=$(fdtget -l "$orig" "$pwr") || die "kernel: stock Ukee dtb has no GPU pwrlevels node"
    while IFS= read -r node; do
        [[ -n $node ]] || continue
        reg=$(fdtget -t u "$orig" "$pwr/$node" reg) || die "kernel: fdtget reg failed for $node"
        gpu_freq=$(fdtget -t u "$orig" "$pwr/$node" qcom,gpu-freq) || die "kernel: fdtget gpu-freq failed for $node"
        bus_freq=$(fdtget -t u "$orig" "$pwr/$node" qcom,bus-freq) || die "kernel: fdtget bus-freq failed for $node"
        bus_min=$(fdtget -t u "$orig" "$pwr/$node" qcom,bus-min) || die "kernel: fdtget bus-min failed for $node"
        bus_max=$(fdtget -t u "$orig" "$pwr/$node" qcom,bus-max) || die "kernel: fdtget bus-max failed for $node"
        level=$(fdtget -t u "$orig" "$pwr/$node" qcom,level) || die "kernel: fdtget level failed for $node"
        cx_level=$(fdtget -t u "$orig" "$pwr/$node" qcom,cx-level) || die "kernel: fdtget cx-level failed for $node"
        acd_level=$(fdtget -t x "$orig" "$pwr/$node" qcom,acd-level) || die "kernel: fdtget acd-level failed for $node"
        fdtput -c "$new" "$pwr/$node" || die "kernel: fdtput could not create $pwr/$node"
        fdtput -t u "$new" "$pwr/$node" qcom,cx-level "$cx_level" || die "kernel: fdtput cx-level failed"
        fdtput -t x "$new" "$pwr/$node" qcom,acd-level "$acd_level" || die "kernel: fdtput acd-level failed"
        fdtput -t u "$new" "$pwr/$node" qcom,bus-max "$bus_max" || die "kernel: fdtput bus-max failed"
        fdtput -t u "$new" "$pwr/$node" qcom,bus-min "$bus_min" || die "kernel: fdtput bus-min failed"
        fdtput -t u "$new" "$pwr/$node" qcom,bus-freq "$bus_freq" || die "kernel: fdtput bus-freq failed"
        fdtput -t u "$new" "$pwr/$node" qcom,level "$level" || die "kernel: fdtput level failed"
        fdtput -t u "$new" "$pwr/$node" qcom,gpu-freq "$gpu_freq" || die "kernel: fdtput gpu-freq failed"
        fdtput -t u "$new" "$pwr/$node" reg "$reg" || die "kernel: fdtput reg failed"
    done < <(printf '%s\n' "$node_list" | sort -r)
    initial=$(fdtget -t u "$orig" "$kgsl" qcom,initial-pwrlevel) || die "kernel: fdtget initial-pwrlevel failed"
    fdtput -t u "$new" "$kgsl" qcom,initial-pwrlevel "$initial" || die "kernel: fdtput initial-pwrlevel failed"
}

# Replace the vendor_boot dtb component (in place, path relative to current dir
# after magiskboot unpack -h) with the installer dtb, keeping the base Ukee GPU
# frequency/voltage table like anykernel.sh does.
kernel_adapt_vendor_boot_dtb() {
    local old=$1 new="$KERNEL_DTB_DIR/dtb" split="$WORK/kernel_ak3/dtb_split"
    local f model ukee="" old_sha new_sha
    [[ -f $old ]] || die "kernel: vendor_boot has no dtb component"
    [[ -f $new ]] || die "kernel: installer _dtb.7z has no dtb"
    command -v fdtget >/dev/null 2>&1 && command -v fdtput >/dev/null 2>&1 \
        || die "kernel: fdtget/fdtput (device-tree-compiler) are required for the Melt dtb"
    rm -rf "$split"; mkdir -p "$split"
    python3 - "$old" "$split" <<'PY'
import sys
from pathlib import Path

src = Path(sys.argv[1])
out = Path(sys.argv[2])
data = src.read_bytes()
magic = b"\xd0\x0d\xfe\xed"
off = 0
idx = 0
while off + 8 <= len(data) and data[off:off + 4] == magic:
    size = int.from_bytes(data[off + 4:off + 8], "big")
    if size < 8 or off + size > len(data):
        break
    (out / ("dtb-%d" % idx)).write_bytes(data[off:off + size])
    idx += 1
    off += size
if idx == 0:
    print("kernel: no DTB blocks found in the vendor_boot dtb component", file=sys.stderr)
    sys.exit(1)
PY
    while IFS= read -r f; do
        model=$(fdtget -t s "$f" / model 2>/dev/null || true)
        if [[ $model == "Qualcomm Technologies, Inc. Ukee SoC" ]]; then
            ukee=$f
            break
        fi
    done < <(find "$split" -maxdepth 1 -type f -name 'dtb-*' | sort -V)
    [[ -n $ukee ]] || die "kernel: Ukee DTB not found in the vendor_boot dtb component"
    old_sha=$(sha1sum "$ukee" | awk '{print $1}')
    new_sha=$(sha1sum "$new" | awk '{print $1}')
    cp -f "$new" "$old"
    if [[ $old_sha != "$new_sha" ]]; then
        kernel_copy_gpu_pwrlevels_conf "$ukee" "$old"
        ok "kernel: vendor_boot dtb replaced from installer; GPU pwrlevels copied from stock Ukee DTB"
    else
        log "kernel: vendor_boot dtb replaced from installer (identical Ukee DTB)"
    fi
    rm -rf "$split"
}

kernel_install_vendor_dlkm_modules() {
    kernel_enabled || return 0
    local moddir="$B_FS/vendor_dlkm/lib/modules" src="$KERNEL_MODULES_DIR/_vendor_dlkm_modules"
    [[ -d $src ]] || die "kernel: _vendor_dlkm_modules missing"
    if [[ ! -d $moddir ]]; then
        die "kernel: base vendor_dlkm has no lib/modules directory; cannot replace the stock modules"
    fi
    log "kernel: replacing vendor_dlkm/lib/modules with Melt modules"
    find "$moddir" -mindepth 1 -maxdepth 1 -exec rm -rf {} +
    cp -a "$src/." "$moddir/"
    find "$moddir" -type f -exec chmod 0644 {} +
    python3 "$SCRIPT_DIR/kernel_modules_config.py" "$B_FS" vendor_dlkm lib/modules \
        || die "kernel: cannot add vendor_dlkm fs_config/file_contexts entries for Melt modules"
    ok "kernel: vendor_dlkm/lib/modules now has $(find "$moddir" -maxdepth 1 -type f -name '*.ko' | wc -l) Melt modules"
}

# Called from patch_vendor_boot for the cpio that contains lib/modules.
# Replaces the embedded module tree in the cpio in-place and rewrites lib/modules
# entries with magiskboot (the file tree was already extracted to $x).
kernel_install_vendor_boot_modules_cpio() { # cpio_file extracted_dir
    kernel_enabled || return 1
    local cp=$1 x=$2 moddir="$2/lib/modules" src="$KERNEL_MODULES_DIR/_vendor_boot_modules"
    [[ -d $moddir ]] || return 1
    [[ -d $src ]] || die "kernel: _vendor_boot_modules missing"
    rm -rf "$moddir"; mkdir -p "$moddir"
    cp -a "$src/." "$moddir/"
    find "$moddir" -type f -exec chmod 0644 {} +
    local -a cmds=("rm -r lib/modules" "mkdir 0755 lib/modules")
    local f rel
    while IFS= read -r -d '' f; do
        rel=${f#"$x/"}
        cmds+=("add 0644 $rel $f")
    done < <(find "$moddir" -type f -print0 | sort -z)
    if ! magiskboot cpio "$cp" "${cmds[@]}" > "$WORK/kernel_vendor_boot_cpio.log" 2>&1; then
        tail -n 20 "$WORK/kernel_vendor_boot_cpio.log" >&2 || true
        die "kernel: failed to replace vendor_boot ramdisk lib/modules with Melt modules"
    fi
    return 0
}
