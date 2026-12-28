#!/usr/bin/env bash
# =============================================================================
#  port_extras.sh - extras for scripts/port.sh (sourced, functions only)
#
#  Uses helpers and variables from port.sh:
#    log ok warn die is_true get_prop set_prop
#    P_FS B_FS TOOLS_DIR WORK SCRIPT_DIR
#
#  Fungsi:
#    fix_aod_overlay            A17 AOD: overlay config_dozeComponent -> MiuiDozeService + dozeSupportsAodWallpaper
#    dolphin_fix                disable QTI libdolphin.so (AIDL perf2 absent -> perf-hal retry spam)
#    fix_rro_signatures         re-sign v1-only/unsigned static overlays (Android 16+ requires v2/v3), issue #5
#    fix_miui_idmap_policy      patch libmiui_runtime idmap policy + force re-sign the MIUI framework overlays
#    millet_fix                 set ro.millet.netlink to the marble value
#    unlock_device_features     enable extra features in product/etc/device_features/*.xml
#    material_props             HyperOS 4 material props (Advanced textures / Visual style), issue yudharn/Porting-HyperOS-Marble#5
#    disable_setupwizard_pai    skip the Google SetupWizard "More apps" (Play VPA/PAI) step
#    fix_provision_pai_overlay  static RRO on com.android.provision: no Play final hold / PAI-VPA installs
#    extra_props                extra props borrowed from CraftyOS RC1.0, issue yudharn/Porting-HyperOS-Marble#9 (EXTRA_PROPS=true default)
#    memory_extension_fix       disable the donor ExtM memory extension (4 GB) by default
#    privacy_display_fix        hide the donor Xiaomi Privacy Display entry (marble has no privacy display hardware)
#    hide_ai_key                hide the donor "AI button" Settings entry, issue yudharn/Porting-HyperOS-Marble#6
#    drop_rear_screen           drop the donor rear-screen payload, issue yudharn/Porting-HyperOS-Marble#7
#    drop_autoinstall_packages  drop Play Auto Install (PAI/VPA) stubs and configs (android.autoinstalls.config.*)
#    cellbroadcast_from_base    donor without the cell broadcast receiver -> take the base one, issue #3
#    files_from_base            bootanimation, VoiceTrigger (base A15), light props (HyperOS-Port-Python)
# =============================================================================

AOD_FIX=${AOD_FIX:-auto}            # auto | true | false
DOLPHIN_FIX=${DOLPHIN_FIX:-true}
MILLET_FIX=${MILLET_FIX:-true}
MEMORY_EXTENSION=${MEMORY_EXTENSION:-true}  # true (default): force persist.miui.extm.enable=0 | off/keep donor
# UNLOCK_FEATURES (default and format) is declared in the port.sh config block.

# ------------------------------------------------------------------ helper APK
# apk_tool d|b <input> <output>  (apktool from the toolkit, then apktool in PATH, then APKEditor.jar)
apk_tool() {
    local mode=$1 in=$2 out=$3 at="$TOOLS_DIR/bin/apktool"
    if [[ -f $at/apktool ]]; then
        chmod +x "$at/apktool" 2>/dev/null || true
        "$at/apktool" "$mode" "$in" -o "$out" -f > "$WORK/apktool.log" 2>&1
    elif command -v apktool >/dev/null; then
        apktool "$mode" "$in" -o "$out" -f > "$WORK/apktool.log" 2>&1
    elif [[ -f $at/APKEditor.jar ]]; then
        java -jar "$at/APKEditor.jar" "$mode" -i "$in" -o "$out" -f > "$WORK/apktool.log" 2>&1
    else
        echo "apktool/APKEditor not found in $at or PATH" > "$WORK/apktool.log"
        return 127
    fi
}

# apk_sign <apk>: zipalign + sign with a test key (in place). A preinstalled
# overlay on system/product does not need the same signature as the target
# (that check applies only to non-preloaded overlays), but Android 16+ rejects
# an overlay that has no v2/v3 signature ("No APK Signature Scheme v2 signature").
# apksigner also writes a v4 sidecar <apk>.idsig; it must NOT be shipped next to a
# system overlay: PackageManager then tries APK Signature Scheme v4, fs-verity fails
# on the image (EACCES) and the whole overlay scan fails.
apk_sign() {
    local apk=$1 ks="$WORK/port_test.jks"
    if ! command -v apksigner >/dev/null; then
        warn "sign: apksigner not found, $(basename "$apk") not signed (overlay may be rejected by PackageManager)"
        return 0
    fi
    if command -v zipalign >/dev/null; then
        zipalign -f -p 4 "$apk" "$apk.al" && mv -f "$apk.al" "$apk" || true
    fi
    if [[ ! -f $ks ]]; then
        keytool -genkeypair -keystore "$ks" -storepass android -keypass android -alias port \
            -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=port" >/dev/null 2>&1 \
            || { warn "sign: keytool failed to create the test key"; return 0; }
    fi
    if apksigner sign --ks "$ks" --ks-pass pass:android --key-pass pass:android \
            --v2-signing-enabled true --v3-signing-enabled true "$apk" >/dev/null 2>&1; then
        rm -f "$apk.idsig"
        ok "sign: $(basename "$apk") signed (test key)"
    else
        rm -f "$apk.idsig"
        warn "sign: apksigner failed for $(basename "$apk")"
    fi
}

# apk_has_sig_block <apk>: 0 when the APK has an APK Signing Block (v2/v3/v3.1).
# Fast check without starting Java: read the EOCD, then the 16 bytes right before
# the central directory (the magic sits at the end of the APK Signing Block).
apk_has_sig_block() {
    python3 - "$1" <<'PY'
import struct, sys
try:
    with open(sys.argv[1], "rb") as fh:
        fh.seek(0, 2)
        size = fh.tell()
        tail_len = min(size, 65557)
        fh.seek(size - tail_len)
        tail = fh.read(tail_len)
        i = tail.rfind(b"PK\x05\x06")
        if i < 0 or i + 22 > len(tail):
            sys.exit(1)
        cd_off = struct.unpack_from("<I", tail, i + 16)[0]
        if cd_off == 0xFFFFFFFF:
            # zip64: the Zip64 EOCD locator sits right before the EOCD
            j = tail.rfind(b"PK\x06\x07", 0, i)
            if j < 0 or j + 20 > len(tail):
                sys.exit(1)
            z_off = struct.unpack_from("<Q", tail, j + 8)[0]
            if z_off + 56 > size:
                sys.exit(1)
            fh.seek(z_off)
            z = fh.read(56)
            if len(z) < 56 or z[:4] != b"PK\x06\x06":
                sys.exit(1)
            cd_off = struct.unpack_from("<Q", z, 48)[0]
        if cd_off < 16 or cd_off > size:
            sys.exit(1)
        fh.seek(cd_off - 16)
        sys.exit(0 if fh.read(16) == b"APK Sig Block 42" else 1)
except OSError:
    sys.exit(1)
PY
}

# ------------------------------------------------------------------ RRO value merge
# merge_overlay_values_from_base <donor_apk> <base_apk> <label>
# Keep the donor APK as the shell (its manifest and resources.arsc structure match the
# A17 framework target), but replace every resource value present in the base overlay
# with the base value, and append base-only resources. Donor-only resources are kept.
# This preserves all base values (including ones unknown in A17) without shipping the
# base A16 resource table as the active RRO.
merge_overlay_values_from_base() {
    local donor=$1 base=$2 label=${3:-overlay}
    local dir="$WORK/overlay_merge_$label" summary
    rm -rf "$dir"
    mkdir -p "$dir"
    if ! apk_tool d "$donor" "$dir/donor"; then
        warn "overlay merge: $label donor decode failed, donor copy kept"; return 0
    fi
    if ! apk_tool d "$base" "$dir/base"; then
        warn "overlay merge: $label base decode failed, donor copy kept"; return 0
    fi
    if ! summary=$(python3 - "$dir/base" "$dir/donor" <<'PY'
import copy
import glob
import os
import sys
import xml.etree.ElementTree as ET

base_dir, donor_dir = sys.argv[1], sys.argv[2]
SKIP = {'public', 'public-group', 'java-symbol', 'add-resource', 'skip', 'eat-comment'}

def values_files(root):
    out = []
    res = os.path.join(root, 'res')
    if not os.path.isdir(res):
        return out
    for d in sorted(glob.glob(os.path.join(res, 'values*'))):
        if os.path.isdir(d):
            for fn in sorted(glob.glob(os.path.join(d, '*.xml'))):
                out.append(fn)
    return out

def key_of(el):
    name = el.get('name')
    if not name or el.tag in SKIP:
        return None
    if el.tag == 'item':
        typ = el.get('type')
        if typ:
            return (typ, name)
    return (el.tag, name)

base_values = {}
for fn in values_files(base_dir):
    try:
        tree = ET.parse(fn)
    except Exception:
        continue
    root = tree.getroot()
    if root.tag != 'resources':
        continue
    for el in list(root):
        key = key_of(el)
        if key is not None:
            base_values[key] = el

found = set()
replaced = 0
for fn in values_files(donor_dir):
    if os.path.basename(fn) == 'public.xml':
        continue
    try:
        tree = ET.parse(fn)
    except Exception:
        continue
    root = tree.getroot()
    if root.tag != 'resources':
        continue
    changed = False
    for idx, el in enumerate(list(root)):
        key = key_of(el)
        if key is None:
            continue
        found.add(key)
        src = base_values.get(key)
        if src is None:
            continue
        new_el = copy.deepcopy(src)
        new_el.tail = el.tail
        root[idx] = new_el
        replaced += 1
        changed = True
    if changed:
        tree.write(fn, encoding='utf-8', xml_declaration=True)

added_keys = [k for k in base_values if k not in found]
if added_keys:
    out = os.path.join(donor_dir, 'res', 'values', 'zz_base_overlay_values.xml')
    os.makedirs(os.path.dirname(out), exist_ok=True)
    if os.path.exists(out):
        tree = ET.parse(out)
        root = tree.getroot()
    else:
        root = ET.Element('resources')
        tree = ET.ElementTree(root)
    for key in added_keys:
        root.append(copy.deepcopy(base_values[key]))
    tree.write(out, encoding='utf-8', xml_declaration=True)

donor_only = len(found - set(base_values))
print(f"replaced={replaced} added={len(added_keys)} donor_only={donor_only}")
PY
); then
        warn "overlay merge: $label value merge failed, donor copy kept"; return 0
    fi
    rm -rf "$dir/donor/original"
    if ! apk_tool b "$dir/donor" "$dir/merged.apk"; then
        warn "overlay merge: $label rebuild failed, donor copy kept"; return 0
    fi
    cp -f "$dir/merged.apk" "$donor"
    ok "overlay merge: $label donor shell + base values ($summary)"
}

# ------------------------------------------------------------------ static RRO signatures
# Android 16/17 PackageManager rejects static overlays that are unsigned or carry
# only a v1 signature: "No APK Signature Scheme v2 signature" (issue #5). The base
# A15 marble overlays copied by overlays_from_base are v1-only, and some donor
# overlays are shipped unsigned (e.g. mi_ext/product/overlay/AICoreConfigOverlay-
# release-unsigned.apk). Preinstalled system/product overlays may use a foreign key
# (only non-preloaded overlays are checked against the target certificate), so any
# overlay lacking an APK Signing Block is re-signed with the port test key.
fix_rro_signatures() {
    local f d n=0 signed=0
    for d in "$P_FS/product/overlay" "$P_FS/mi_ext/product/overlay" "$P_FS/mi_ext/overlay" \
             "$P_FS/system_ext/overlay" "$P_FS/system/overlay" "$P_FS/system/system/overlay"; do
        [[ -d $d ]] || continue
        # a shipped .idsig sidecar makes SystemServer try v4/fs-verity, fail and drop the overlay
        while IFS= read -r -d '' f; do
            rm -f "$f"
            log "overlay sign: removed sidecar ${f#"$P_FS"/}"
        done < <(find "$d" -maxdepth 1 -type f -name '*.idsig' -print0 2>/dev/null)
        while IFS= read -r -d '' f; do
            n=$((n + 1))
            if apk_has_sig_block "$f"; then continue; fi
            log "overlay sign: ${f#"$P_FS"/} has no v2/v3 signature -> signing with the test key"
            apk_sign "$f"
            signed=$((signed + 1))
        done < <(find "$d" -maxdepth 1 -type f -name '*.apk' -print0 2>/dev/null)
    done
    if [[ $signed -eq 0 ]]; then
        log "overlay sign: all $n static overlay(s) already have v2/v3 signatures"
    else
        ok "overlay sign: $signed/$n static overlay(s) re-signed (Android 16+ requires v2/v3)"
    fi
}

# ------------------------------------------------------------------ MIUI idmap policy (Android 17 WebView/GMS)
# libmiui_runtime.so makes zygote build static idmaps for a hardcoded list of MIUI
# overlays with idmap2 policies public+product+signature (0x19). OverlayManagerService
# calculates the fulfilled policy itself: public+product+signature only when the overlay
# signer matches the target framework-ext-res.apk, otherwise public+product (0x09).
# The base framework overlays are re-signed with the port test key (different from the
# Xiaomi framework key), so for them OMS expects 0x09 while zygote created 0x19. OMS
# then rewrites the idmap later in boot; AssetManager.isUpToDate() turns false,
# ResourcesManager logs "Skip appending shared library asset paths..." and WebView/GMS
# die with "Package not found: com.google.android.webview".
#
# Two halves keep zygote and OMS in agreement:
#  1. patch the "signature" idmap2 policy argument in libmiui_runtime.so to "public"
#     (same length, idempotent), so the zygote idmap carries policy 0x09;
#  2. force re-sign the overlays named in libmiui_runtime's hardcoded list with the port
#     test key, so OMS also expects 0x09 even when the shipped copy already had a valid
#     platform v2/v3 signature (e.g. the base MiuiFrameworkTelephonyResOverlay.apk).
# framework-ext-res.apk itself is NOT touched: it is the target and needs its signature
# permissions.
fix_miui_idmap_policy() {
    local f out n=0 resigned=0
    for f in "$P_FS/system_ext/lib64/libmiui_runtime.so" "$P_FS/system_ext/lib/libmiui_runtime.so"; do
        [[ -f $f ]] || continue
        if ! out=$(python3 - "$f" <<'PY'
import sys

path = sys.argv[1]
with open(path, "rb") as fh:
    data = fh.read()
old = b"\x00signature\x00"
new = b"\x00public\x00\x00\x00\x00"
olds = data.count(old)
news = data.count(new)
if olds == 1:
    data = data.replace(old, new, 1)
    with open(path, "wb") as fh:
        fh.write(data)
    print("patched")
elif olds == 0 and news >= 1:
    print("already")
else:
    print(f"unexpected signature={olds} public={news}")
    raise SystemExit(1)
PY
); then
            warn "idmap: ${f#"$P_FS"/} not patched ($out)"
            continue
        fi
        if [[ $out == patched ]]; then
            ok "idmap: ${f#"$P_FS"/} policy signature -> public (matches OMS for test-signed overlays)"
        else
            log "idmap: ${f#"$P_FS"/} already patched"
        fi
        n=$((n + 1))
    done
    [[ $n -gt 0 ]] || log "idmap: libmiui_runtime.so not in the port, skipped"

    local d base
    while IFS= read -r -d '' f; do
        base=$(basename "$f")
        case $base in
            MiuiFrameworkResOverlay.apk|MiuiFrameworkTelephonyResOverlay.apk|\
            MiuiDefaultConfigOverlay.apk|CcmMiuiFrameworkResOverlay.apk|\
            FrameworkExtResCustomizedRegionOverlay.apk|MiuiProcessResOverlay.apk) ;;
            *) continue ;;
        esac
        log "idmap: forcing port test-key re-sign of ${f#"$P_FS"/} (in libmiui_runtime idmap list)"
        apk_sign "$f"
        resigned=$((resigned + 1))
    done < <(
        for d in "$P_FS/product/overlay" "$P_FS/mi_ext/product/overlay" "$P_FS/mi_ext/overlay" \
                 "$P_FS/system_ext/overlay" "$P_FS/system/overlay" "$P_FS/system/system/overlay"; do
            [[ -d $d ]] || continue
            find "$d" -maxdepth 1 -type f -name '*.apk' -print0 2>/dev/null
        done
    )
    if [[ $resigned -gt 0 ]]; then
        ok "idmap: $resigned MIUI framework overlay(s) re-signed with the port test key"
    else
        log "idmap: no MIUI framework overlay from the libmiui_runtime list in the port"
    fi
}

# ------------------------------------------------------------------ Dolphin
# Qualcomm libdolphin.so is dlopen()ed by SurfaceFlinger (and a few QTI clients)
# for frame pacing / smart touch / target-FPS perf hints. Its enable flag is read
# through PerfProxy::perfGetProp -> QTI perf_get_prop; with the AIDL perf2 HAL
# intentionally absent (a10f7bd) that returns the default "1" and ignores the
# Android prop vendor.perf.dolphin.enable=0. Every SF hint then logs
# "Dolphin: perf-hal not ready (rc=-1), retry in 1s" (spam whenever SF composes,
# notably the AOD loop). Replacing the library with a tiny stub makes dlopen()
# fail cleanly so SF uses its built-in QtiNullExtension stubs (no hooks, no spam).
dolphin_fix() {
    local f n=0
    if ! is_true "$DOLPHIN_FIX"; then
        log "dolphin: disabled (DOLPHIN_FIX=$DOLPHIN_FIX)"; return 0
    fi
    while IFS= read -r -d '' f; do
        printf '%s\n' 'dolphin disabled by port build' > "$f" || {
            warn "dolphin: cannot overwrite $f"; return 1; }
        n=$((n + 1))
        log "dolphin: stubbed $f"
    done < <(find "$P_FS/system_ext" "$P_FS/system" "$P_FS/product" \
                  -type f -name libdolphin.so -print0 2>/dev/null || true)
    if [[ $n -eq 0 ]]; then
        log "dolphin: libdolphin.so not in the port, skipped"; return 0
    fi
    ok "dolphin: libdolphin.so disabled in $n file(s) (SF falls back to QtiNullExtension)"
}

# ------------------------------------------------------------------ AOD
# A17 SystemUI drives the MIUIAod plugin lifecycle (DozeHost enter/hide fade
# animations, MiuiShowStyleController 10 s AOD timeout, onDreamingStarted /
# onSystemUIAction) only from com.android.keyguard.doze.MiuiDozeService. The
# marble base DevicesAndroidOverlay/FrameworksResCommon_Sys point
# config_dozeComponent at the AOSP com.android.systemui.doze.DozeService (or at
# com.miui.aod.doze.DozeService), so the plugin only gets onCreate/setDozeRequester
# (no fade, no timeout, and "requested error2" on wake). Point config_dozeComponent
# at MiuiDozeService when the donor SystemUI ships it; otherwise fall back to the
# SystemUI DozeService. Also set config_dozeSupportsAodWallpaper=true in
# DevicesAndroidOverlay: framework-res defaults it to false, A17 CN overlays set true.
fix_aod_overlay() {
    local f apk dec out rc sui target=com.android.systemui/com.android.systemui.doze.DozeService
    local n=0 pkgs="" skip_aod=0
    if [[ $AOD_FIX == false ]]; then log "AOD: disabled (AOD_FIX=false)"; return 0; fi

    # HyperOS 2/3/4: doze lives in SystemUI as com.android.keyguard.doze.MiuiDozeService;
    # older SystemUI only has com.android.systemui.doze.DozeService.
    sui=$(find "$P_FS/system_ext" "$P_FS/product" -type f \
              \( -name 'MiuiSystemUI.apk' -o -name 'SystemUI.apk' \) 2>/dev/null | head -n1 || true)
    if [[ -n $sui ]] && python3 - "$sui" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
sys.exit(0 if any(b"Lcom/android/keyguard/doze/MiuiDozeService;" in z.read(n)
                   for n in z.namelist() if n.endswith(".dex")) else 1)
PY
    then target=com.android.systemui/com.android.keyguard.doze.MiuiDozeService; fi
    log "AOD: doze target = $target"

    # Legacy donor without MiuiDozeService: if the donor ships com.miui.aod, its
    # DozeService (pointed at by the marble overlay) is valid and left alone in auto mode.
    if [[ $target == *systemui.doze.DozeService && $AOD_FIX == auto ]]; then
        pkgs=$(python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" | cut -f1 || true)
        if grep -qx 'com.miui.aod' <<< "$pkgs"; then skip_aod=1; fi
    fi

    for f in DevicesAndroidOverlay.apk FrameworksResCommon_Sys.apk; do
        apk=$(find "$P_FS/product" -type f -name "$f" 2>/dev/null | head -n1 || true)
        if [[ -z $apk ]]; then log "AOD: $f not in the port, skipped"; continue; fi
        if [[ $skip_aod -eq 1 ]]; then
            log "AOD: donor has com.miui.aod, $f kept as-is (AOD_FIX=true to force a patch)"
            continue
        fi
        dec="$WORK/aod_overlay_${f%.apk}"; out="$WORK/${f%.apk}.patched.apk"
        rm -rf "$dec" "$out"
        if ! apk_tool d "$apk" "$dec"; then
            tail -n 15 "$WORK/apktool.log" >&2
            warn "AOD: $f decode failed, kept as-is"; continue
        fi
        rc=0
        python3 - "$dec" "$target" "$f" <<'PY' || rc=$?
import glob
import os
import re
import sys

dec, target, name = sys.argv[1], sys.argv[2], sys.argv[3]
changed = False
pat = re.compile(r'(<string name="config_dozeComponent">)[^<]*(</string>)')
for fn in sorted(glob.glob(os.path.join(dec, "res", "values*", "*.xml"))):
    s = open(fn, encoding="utf-8").read()
    ns = pat.sub(lambda m: m.group(1) + target + m.group(2), s)
    if ns != s:
        open(fn, "w", encoding="utf-8").write(ns)
        changed = True

if name == "DevicesAndroidOverlay.apk":
    vals = os.path.join(dec, "res", "values")
    os.makedirs(vals, exist_ok=True)
    bf = os.path.join(vals, "bools.xml")
    s = open(bf, encoding="utf-8").read() if os.path.isfile(bf) else \
        '<?xml version="1.0" encoding="utf-8"?>\n<resources>\n</resources>\n'
    if re.search(r'<bool name="config_dozeSupportsAodWallpaper">(.*?)</bool>', s, re.S):
        ns = re.sub(r'(<bool name="config_dozeSupportsAodWallpaper">).*?(</bool>)',
                    lambda m: m.group(1) + "true" + m.group(2), s, count=1, flags=re.S)
    elif 'name="config_dozeSupportsAodWallpaper"' in s:
        ns = s
    else:
        ns = s.replace("</resources>",
                       '    <bool name="config_dozeSupportsAodWallpaper">true</bool>\n</resources>', 1)
    if ns != s:
        open(bf, "w", encoding="utf-8").write(ns)
        changed = True
    pf = os.path.join(vals, "public.xml")
    if os.path.isfile(pf):
        ps = open(pf, encoding="utf-8").read()
        if 'name="config_dozeSupportsAodWallpaper"' not in ps:
            ids = [int(x, 16) for x in re.findall(
                r'<public type="bool" name="[^"]+" id="(0x[0-9a-fA-F]+)"', ps)]
            nid = (max(ids) + 1) if ids else 0x7f020000
            ps = ps.replace(
                "</resources>",
                '    <public type="bool" name="config_dozeSupportsAodWallpaper" id="0x%08x" />\n</resources>' % nid, 1)
            open(pf, "w", encoding="utf-8").write(ps)
            changed = True

if changed:
    # aapt2 rejects the private framework interpolator ref as @android:...; @*android:... works.
    for fn in glob.glob(os.path.join(dec, "res", "anim*", "*.xml")):
        s = open(fn, encoding="utf-8").read()
        ns = s.replace("@android:interpolator/decelerate_quart",
                       "@*android:interpolator/decelerate_quart")
        if ns != s:
            open(fn, "w", encoding="utf-8").write(ns)
    sys.exit(0)
sys.exit(3)
PY
        if [[ $rc -eq 3 ]]; then
            log "AOD: $f already up to date"; continue
        elif [[ $rc -ne 0 ]]; then
            warn "AOD: $f value edit failed, kept as-is"; continue
        fi
        rm -rf "$dec/original"
        if ! apk_tool b "$dec" "$out"; then
            tail -n 15 "$WORK/apktool.log" >&2
            warn "AOD: $f rebuild failed, kept as-is"; continue
        fi
        apk_sign "$out"
        cp -f "$out" "$apk"
        n=$((n + 1))
        ok "AOD: $f patched, config_dozeComponent -> $target"
    done
    if [[ $n -gt 0 ]]; then ok "AOD: $n overlay(s) patched"; fi
}

# ------------------------------------------------------------------ Millet
# ro.millet.netlink = the netlink number the kernel registers for Millet (app freezing).
# Must match the kernel in use. The marble millet_core.ko calls
# __netlink_kernel_create(..., 30), while the donor product/etc/build.prop sets 31:
# libmillet_comm's socket(AF_NETLINK, SOCK_RAW, 31) then fails with
# EPROTONOSUPPORT and millet_monitor exits/restarts every ~9s. The firmware-only
# base zip usually has no product build.prop and base vendor/odm carry no key, so
# fall back to the marble kernel value 30 instead of keeping the donor 31.
# Remove the key from the other donor partitions so nothing overrides it.
millet_fix() {
    local key=ro.millet.netlink marble_val=30 val="" src="" f old
    is_true "$MILLET_FIX" || { log "Millet: disabled (MILLET_FIX=false)"; return 0; }
    for f in "$B_FS/product/etc/build.prop" "$B_FS/vendor/build.prop" "$B_FS"/odm/etc/*build.prop; do
        [[ -f $f ]] || continue
        val=$(get_prop "$f" "$key")
        if [[ -n $val ]]; then src="base ${f#"$B_FS"/}"; break; fi
    done
    if [[ -z $val ]]; then
        val=$marble_val
        src="marble millet_core.ko netlink $marble_val"
        log "Millet: $key not found in the marble base (product/vendor/odm), using marble kernel value $val (millet_core.ko registers netlink $val)"
    fi
    old=$(cat "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop" \
              "$P_FS/product/etc/build.prop" "$P_FS/mi_ext/etc/build.prop" 2>/dev/null \
          | sed -n "s/^${key//./\\.}=//p" | tail -n1 || true)
    for f in "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop" "$P_FS/mi_ext/etc/build.prop"; do
        if [[ -f $f ]]; then sed -i "/^${key//./\\.}=/d" "$f"; fi
    done
    set_prop "$P_FS/product/etc/build.prop" "$key" "$val"
    ok "Millet: $key = $val (from $src; donor: ${old:-empty})"
    log "Millet: with a custom MELT_URL kernel, this value must match the netlink that kernel registers"
}

# ------------------------------------------------------------------ device_features
unlock_device_features() {
    local d="$P_FS/product/etc/device_features" out
    local feats=${UNLOCK_FEATURES:-}
    case ${feats,,} in
        ""|none|off|false) log "device_features: UNLOCK_FEATURES=${feats:-empty}, skipped"; return 0 ;;
    esac
    if [[ ! -d $d ]]; then warn "device_features: $d does not exist, skipped"; return 0; fi
    # shellcheck disable=SC2086  # the spec list is intentionally split
    if ! out=$(python3 "$SCRIPT_DIR/device_features_unlock.py" "$d" $feats 2>&1); then
        printf '    %s\n' "$out" >&2
        warn "device_features: unlock failed, files left unchanged"
        return 0
    fi
    while IFS= read -r f; do printf '    %s\n' "$f"; done <<< "$out"
    ok "device_features: unlock done (UNLOCK_FEATURES)"
}

# ------------------------------------------------------------------ material UI (issue yudharn/Porting-HyperOS-Marble#5)
# HyperOS 4 Settings only shows "Advanced textures" when
# persist.sys.background_blur_supported=true, and "Visual style" when
# persist.sys.bionic_material_supported=true; miuix HyperMaterialUtils also reads
# background_blur_status_default / background_blur_version / advanced_visual_release.
# The donor ROM does not ship these props, so both toggles are missing. They are
# persist.* props: the build.prop value applies on a clean /data and is stored in
# /data/property afterwards, so an update keeps the value it already had.
MATERIAL_PROPS=${MATERIAL_PROPS:-auto}     # auto = Android 16+ donor with a blur-capable base | true | false
SETUPWIZARD_PAI_FIX=${SETUPWIZARD_PAI_FIX:-true}  # true | false: hide the SetupWizard "More apps" (Play VPA/PAI) step
PROVISION_PAI_FIX=${PROVISION_PAI_FIX:-true}      # true | false: static RRO on com.android.provision (no Play final hold / PAI-VPA installs)
AI_KEY_FIX=${AI_KEY_FIX:-auto}             # auto = marble only: hide the donor "AI button" Settings entry
PRIVACY_DISPLAY_FIX=${PRIVACY_DISPLAY_FIX:-auto}  # auto = marble only: force ro.sf.support_privacy_shield=false
CELLBROADCAST_FROM_BASE=${CELLBROADCAST_FROM_BASE:-auto}  # auto = donor without the cell broadcast receiver -> take the base one
EXTRA_PROPS=${EXTRA_PROPS:-true}         # true (default) | off: append extra props borrowed from CraftyOS RC1.0 (issue yudharn/Porting-HyperOS-Marble#9)

# set_port_prop KEY VALUE [TARGET]: write KEY=VALUE into TARGET (default
# product/etc/build.prop) and keep every other build.prop that already carries KEY in
# sync. ro.* and persist.* props are write-once, so a stale value in an earlier
# partition would otherwise win.
set_port_prop() {
    local key=$1 val=$2 target=${3:-$P_FS/product/etc/build.prop} ek ev f rel n=0 roots
    ek=${key//./\\.}
    ev=${val//\\/\\\\}; ev=${ev//&/\\&}; ev=${ev//|/\\|}
    roots=("$P_FS/system" "$P_FS/system_ext" "$P_FS/product" "$P_FS/mi_ext")
    if [[ -n ${B_FS:-} ]]; then roots+=("$B_FS/vendor" "$B_FS/odm"); fi
    while IFS= read -r -d '' f; do
        grep -qE "^[[:space:]]*${ek}=" "$f" || continue
        [[ $(get_prop "$f" "$key") == "$val" ]] && continue
        sed -i -E "s|^[[:space:]]*${ek}=.*|$key=$ev|" "$f"
        rel=${f#"$P_FS"/}
        if [[ -n ${B_FS:-} ]]; then rel=${rel#"$B_FS"/}; fi
        ok "prop: $key=$val in $rel"
        n=$((n + 1))
    done < <(find "${roots[@]}" -type f -name '*build.prop' -print0 2>/dev/null)
    if [[ -f $target && $(get_prop "$target" "$key") != "$val" ]]; then
        set_prop "$target" "$key" "$val"
        rel=${target#"$P_FS"/}
        if [[ -n ${B_FS:-} ]]; then rel=${rel#"$B_FS"/}; fi
        ok "prop: $key=$val in $rel"
        n=$((n + 1))
    fi
    [[ $n -gt 0 ]] || log "prop: $key is already $val"
}

# ------------------------------------------------------------------ SetupWizard "More apps" (PAI/VPA)
# During the first setup Google SetupWizard (com.google.android.setupwizard) runs its
# PaiWrapper step: it binds Play Store's Play Setup service and launches
# com.android.vending/com.google.android.finsky.setupui.VpaSelectionOptionalStepActivity
# ("More apps" / "Apps will be downloaded over Wi-Fi", strings come from Phonesky).
# The app list is not stored in the ROM: it is a Google Play virtual-preload (VPA)
# response for the device fingerprint (POCO/marble_id/marble), cached by Play Store in
# /data/data/com.android.vending/files/finsky/shared/pai_response_valuestore.pb.
# PaiWrapper checks the flag show_pai_screen_in_main_flow (default true). It reads the
# SetupWizard "phenotype" prefs string first and, when absent (the normal clean /data
# case), falls back to SystemProperties setupwizard.feature.<flag>; the
# SuggestedActionsActivity check uses the same flag. Setting the property to 0 makes
# SetupWizard skip the step, so the screen never appears and nothing is offered for
# download. No ro./persist. prefix is needed: the property is loaded from build.prop
# on every boot (like the other setupwizard.feature.* props in mi_ext/etc/build.prop).
# Hiding the screen alone does NOT stop Play Store: see fix_provision_pai_overlay.
disable_setupwizard_pai() {
    local mode=${SETUPWIZARD_PAI_FIX,,} key=setupwizard.feature.show_pai_screen_in_main_flow
    case $mode in
        ""|true|1|yes|on) ;;
        false|0|no|off)
            log "setupwizard PAI: disabled (SETUPWIZARD_PAI_FIX=$SETUPWIZARD_PAI_FIX)"
            return 0 ;;
        *)
            warn "setupwizard PAI: SETUPWIZARD_PAI_FIX '$SETUPWIZARD_PAI_FIX' unknown (true|false), skipped"
            return 0 ;;
    esac
    if [[ ! -f $P_FS/product/etc/build.prop ]]; then
        warn "setupwizard PAI: $P_FS/product/etc/build.prop does not exist, skipped"
        return 0
    fi
    set_port_prop "$key" 0
    ok "setupwizard PAI: hidden ($key=0: no \"More apps\" VPA/PAI screen during setup)"
}

# ------------------------------------------------------------------ Provision PAI/VPA overlay
# The real SetupWizard flow scripts live in com.android.provision (Provision.apk,
# res/raw/wizard_script_*.xml), NOT in com.google.android.setupwizard: WizardManager
# loads them through PackageManager.getResourcesForApplication("com.android.provision")
# (scriptUri=android.resource://com.android.provision/raw/wizard_script_*), so an RRO
# on SetupWizard does nothing.
# Play Store's "required preload" apps (Files, Google Pay, Find My Device, ...) are
# installed by the Play Setup final hold: GoogleRestore's finish_restore action binds
# PlaySetupServiceV2.runFinalHold and SetupWizard's final_hold action does the same;
# both start VpaService (installdefault/installrequired), which installs the server
# list from PreloadsResponse regardless of the hidden "More apps" screen and the
# removed autoinstalls stub.
# A static RRO on com.android.provision (package com.magicporter.paifix, targetSdk 37)
# replaces the five scripts and drops only the wizard:uri attribute from the
# finish_restore/final_hold/usb_migration_final_hold/final_hold_before_work_setup
# WizardAction tags. Those actions become no-ops (no intent -> default result /
# next action), so runFinalHold is never called and nothing is auto-installed.
# GoogleRestore stays installed; SetupWizard/Play Store APKs are untouched.
# NOTE: the deferred PAI notification after setup is a separate Play Store hygiene
# job (DeferredVpaNotificationHygieneJob); it only offers the apps and is not
# triggered by these scripts.
fix_provision_pai_overlay() {
    local mode=${PROVISION_PAI_FIX,,} apk="" dir out jar="" summary
    case $mode in
        ""|true|1|yes|on) ;;
        false|0|no|off)
            log "provision PAI: disabled (PROVISION_PAI_FIX=$PROVISION_PAI_FIX)"
            return 0 ;;
        *)
            warn "provision PAI: PROVISION_PAI_FIX '$PROVISION_PAI_FIX' unknown (true|false), skipped"
            return 0 ;;
    esac
    apk="$P_FS/system_ext/priv-app/Provision/Provision.apk"
    if [[ ! -f $apk ]]; then
        apk=$(find "$P_FS" -type f -name 'Provision.apk' -print -quit 2>/dev/null || true)
    fi
    if [[ -z $apk || ! -f $apk ]]; then
        log "provision PAI: Provision.apk (com.android.provision) not in the port, skipped"
        return 0
    fi
    if [[ $(python3 "$SCRIPT_DIR/apk_index.py" --apk "$apk" 2>/dev/null || true) != com.android.provision ]]; then
        warn "provision PAI: $apk is not com.android.provision, skipped"
        return 0
    fi
    dir="$WORK/provision_pai_overlay"
    out="$WORK/ProvisionPaiFix.apk"
    rm -rf "$dir" "$out"
    mkdir -p "$dir"
    local args=()
    # apktool.jar bundles prebuilt/linux/aapt2 + prebuilt/android-framework.jar
    for jar in "${APKTOOL_JAR:-}" "$TOOLS_DIR/bin/apktool/apktool.jar" \
               "$TOOLS_DIR/bin/fwtools/apktool.jar" "$TOOLS_DIR/bin/apktool.jar"; do
        if [[ -n $jar && -f $jar ]]; then
            args=(--apktool-jar "$jar")
            break
        fi
        jar=""
    done
    if ! summary=$(python3 "$SCRIPT_DIR/provision_pai_overlay.py" "$apk" "$dir" --out "$out" \
                       ${args[@]+"${args[@]}"} 2>"$WORK/provision_pai_overlay.log"); then
        warn "provision PAI: overlay build failed, skipped: $(tail -n 3 "$WORK/provision_pai_overlay.log" 2>/dev/null | tr '\n' ' ')"
        return 0
    fi
    if [[ ! -f $out ]]; then
        warn "provision PAI: overlay build produced no APK, skipped"
        return 0
    fi
    apk_sign "$out"
    mkdir -p "$P_FS/product/overlay"
    cp -f "$out" "$P_FS/product/overlay/ProvisionPaiFix.apk"
    rm -f "$P_FS/product/overlay/ProvisionPaiFix.apk.idsig"
    ok "provision PAI: product/overlay/ProvisionPaiFix.apk (com.magicporter.paifix -> com.android.provision; $summary)"
}

material_props() {
    local mode=${MATERIAL_PROPS,,} sdk blur kv
    case $mode in
        ""|auto) mode=auto ;;
        true|1|yes) mode=true ;;
        false|0|no|off) log "material props: disabled (MATERIAL_PROPS=$MATERIAL_PROPS)"; return 0 ;;
        *) warn "material props: MATERIAL_PROPS '$MATERIAL_PROPS' unknown (auto|true|false), using auto"; mode=auto ;;
    esac
    sdk=$(get_prop "$P_FS/system/system/build.prop" ro.build.version.sdk)
    if [[ $mode == auto && ${sdk:-0} -lt 36 ]]; then
        log "material props: donor API ${sdk:-unknown} < 36, the HyperOS 4 material toggles do not exist there, skipped"
        return 0
    fi
    # the toggles only make sense when the display stack can actually blur: the base
    # vendor owns ro.surface_flinger.supports_background_blur (prop_merge keeps it)
    blur=$(base_hw_prop ro.surface_flinger.supports_background_blur)
    if [[ $mode == auto && ( ${blur,,} == 0 || ${blur,,} == false ) ]]; then
        warn "material props: the base vendor reports ro.surface_flinger.supports_background_blur=$blur -> the toggles would appear without a working blur, skipped (MATERIAL_PROPS=true forces it)"
        return 0
    fi
    if [[ ! -f $P_FS/product/etc/build.prop ]]; then
        warn "material props: $P_FS/product/etc/build.prop does not exist, skipped"
        return 0
    fi
    for kv in persist.sys.background_blur_supported=true \
              persist.sys.background_blur_status_default=true \
              persist.sys.background_blur_version=2 \
              persist.sys.advanced_visual_release=4 \
              persist.sys.bionic_material_supported=true; do
        set_port_prop "${kv%%=*}" "${kv#*=}"
    done
    ok "material props: Advanced textures + Visual style enabled (donor API ${sdk:-unknown}, base blur=${blur:-unset})"
}

# ------------------------------------------------------------------ Memory extension (ExtM) off by default
# The donor enables Xiaomi's ExtM swap file (/data/extm/extm_file) on the very first
# boot: product/etc/build.prop and system_ext/etc/build.prop set
# persist.miui.extm.enable=1, and system_perf_init reads perfinit.conf (extm_on=1)
# plus perfinit_bdsize_zram.conf (def_bdsize=4.0 for the 12 GB RAM / 256 GB flash
# marble -> bdsize=4096, shown in Settings as "4.0 GB"). It is purely a virtual-memory
# feature that costs /data space and swap I/O; keep it off unless the user turns it on.
# MEMORY_EXTENSION=off keeps the donor value.
memory_extension_fix() {
    local mode=${MEMORY_EXTENSION,,} key=persist.miui.extm.enable
    case $mode in
        ""|true|1|yes|on) ;;
        false|0|no|off)
            log "memory extension: kept (MEMORY_EXTENSION=$MEMORY_EXTENSION)"
            return 0 ;;
        *)
            warn "memory extension: MEMORY_EXTENSION '$MEMORY_EXTENSION' unknown (true|false), skipped"
            return 0 ;;
    esac
    if [[ ! -f $P_FS/product/etc/build.prop ]]; then
        warn "memory extension: $P_FS/product/etc/build.prop does not exist, skipped"
        return 0
    fi
    set_port_prop "$key" 0
    ok "memory extension: disabled by default ($key=0; ExtM swap file is not set up on first boot)"
}

# ------------------------------------------------------------------ Xiaomi Privacy Display (anti-peeping)
# A donor from a device with a hardware privacy display (e.g. Xiaomi 18 Pro,
# hongkong_global OS4.0.8.0.XFRMIXM) sets ro.sf.support_privacy_shield=true in
# product/etc/build.prop. Android 17 Settings (PrivacyDisplayPreferenceController)
# and SecurityCenter (PeepProtectionBannerProvider, PeepProtectionPageProvider)
# read that prop as the hardware gate, so marble (no privacy display panel) still
# shows the "Xiaomi Privacy Display" entry in Privacy & protection. The prop is
# ro.* and read once from build.prop at boot, so it has to be forced to false in
# the image instead of resetprop at runtime.
# PRIVACY_DISPLAY_FIX: auto = marble only | true | false
privacy_display_fix() {
    local mode=${PRIVACY_DISPLAY_FIX,,} key=ro.sf.support_privacy_shield ek f cur n=0
    case $mode in
        ""|auto) mode=auto ;;
        true|1|yes|on) mode=true ;;
        false|0|no|off) log "privacy display: disabled (PRIVACY_DISPLAY_FIX=$PRIVACY_DISPLAY_FIX)"; return 0 ;;
        *) warn "privacy display: PRIVACY_DISPLAY_FIX '$PRIVACY_DISPLAY_FIX' unknown (auto|true|false), using auto"; mode=auto ;;
    esac
    if [[ $mode == auto && $TARGET_DEVICE != marble ]]; then
        log "privacy display: auto only applies to marble (TARGET_DEVICE=$TARGET_DEVICE), skipped"
        return 0
    fi
    ek=${key//./\\.}
    while IFS= read -r -d '' f; do
        grep -qE "^${ek}=" "$f" || continue
        cur=$(get_prop "$f" "$key")
        if [[ ${cur,,} == false ]]; then
            log "privacy display: $key already false in ${f#"$P_FS"/}"
            continue
        fi
        set_prop "$f" "$key" false
        ok "privacy display: $key=${cur:-unset} -> false in ${f#"$P_FS"/} (marble has no privacy display hardware)"
        n=$((n + 1))
    done < <(find "$P_FS" -type f -name '*build.prop' -print0 2>/dev/null)
    if [[ $n -eq 0 ]]; then
        log "privacy display: $key is not enabled in the port build.prop files, nothing to hide"
    fi
}

# ------------------------------------------------------------------ Extra props borrowed from CraftyOS RC1.0 (issue yudharn/Porting-HyperOS-Marble#9)
# A conservative subset of extra props borrowed from the CraftyOS RC1.0 reference build:
# scheduler/affinity/minfree, perf HAL / input boost, audio HIFI/offload, and the
# haptics flags. On by default; EXTRA_PROPS=off (or the workflow input
# extra_props=off) disables the whole subset.
# Deliberately NOT included, because they are flagged "not recommended" in issue
# yudharn/Porting-HyperOS-Marble#9 or change a system limit/security/display behaviour:
#   ro.control_privapp_permissions=log, debug.sf.hw, debug.egl.hw,
#   debug.hwui.use_hint_manager, persist.sys.enable_templimit=false,
#   persist.miui.density_v2=440, persist.sys.shutdown.mode=hibernate,
#   ro.config.hw_quickpoweron, vendor.display.enable_dpps_dynamic_fps=0,
#   ro.vendor.display.cwb.supported, ro.vendor.display.svi,
#   vendor.display.enable_default_color_mode, video.disable.ubwc,
#   audio.safemedia.bypass, the ro.surface_flinger.set_*_timer_ms overrides,
#   and the identity/branding props of the CraftyOS reference build.
extra_props() {
    local mode=${EXTRA_PROPS,,} pp="$P_FS/product/etc/build.prop"
    local vb="$B_FS/vendor/build.prop" ob="" vendor_ok=1
    local kv k v target n=0
    case $mode in
        ""|off|false|0|no) log "extra props: disabled (EXTRA_PROPS=${EXTRA_PROPS:-true})"; return 0 ;;
        true|on|1|yes) ;;
        *) warn "extra props: EXTRA_PROPS '$EXTRA_PROPS' unknown (off|true), keeping off"; return 0 ;;
    esac
    if [[ ! -f $pp ]]; then warn "extra props: $pp does not exist, skipped"; return 0; fi
    if [[ ! -f $vb ]]; then warn "extra props: $vb does not exist, vendor props will be skipped"; vendor_ok=0; fi
    ob=$(find "$B_FS/odm" -maxdepth 2 -type f -name '*build.prop' 2>/dev/null | head -n1 || true)
    local props=(
        # performance / scheduler / memory -> product
        "persist.sys.miui_animator_sched.sched_threads=2"
        "persist.sys.miui.sf_cores=4-7"
        "ro.miui.affinity.sfui=4-6"
        "ro.miui.affinity.sfre=4-6"
        "ro.miui.affinity.sfuireset=0-6"
        "persist.sys.minfree_def=73728,92160,110592,154832,482560,579072"
        "persist.sys.minfree_6g=73728,92160,110592,258048,663552,903168"
        "persist.sys.minfree_8g=73728,92160,110592,387072,1105920,1451520"
        "dalvik.vm.image-dex2oat-threads=8"
        "dalvik.vm.image-dex2oat-filter=speed"
        # CPU / input boost / perf HAL -> vendor
        "vendor.mm.enable.qcom_parser=16776951"
        "persist.vendor.display.miui.composer_boost=4-7"
        "persist.vendor.qti.input_boost_freq=0:1382400 4:1804800 7:2016000"
        "persist.vendor.qti.input_boost_ms=120"
        "vendor.perf.gesture_fling_boost.enable=true"
        "persist.vendor.cpucore.device_level=3"
        "ro.vendor.qti.soc_name=sm7475"
        "ro.vendor.qti.soc_model=SM7475"
        # audio -> vendor (ro.vendor.audio.* / vendor.audio.*) and product (the rest)
        "ro.vendor.audio.sfx.harmankardon=1"
        "ro.vendor.audio.speaker.surround.boost=110"
        "ro.vendor.audio.surround.support=true"
        "ro.vendor.audio.vocal.support=true"
        "ro.vendor.audio.bass.enhancer.enable=true"
        "ro.vendor.audio.virtualizer.enable=true"
        "ro.vendor.audio.volume.modeler.enable=true"
        "ro.vendor.audio.scenario.support=true"
        "ro.vendor.audio.voice.volume.boost=none"
        "ro.vendor.audio.ring.filter=false"
        "ro.audio.hifi=true"
        "persist.audio.hifi=true"
        "persist.audio.hifi.volume=87"
        "audio.offload.enable=true"
        "audio.offload.pcm.enable=true"
        "audio.offload.pcm.16bit.enable=true"
        "audio.offload.pcm.24bit.enable=true"
        "audio.offload.gapless.enabled=false"
        "vendor.audio.offload.buffer.size.kb=64"
        "aaudio.mmap_policy=2"
        # haptics -> odm (ro.odm.*) and product
        "ro.odm.mm.vibrator.audio_haptic_support=true"
        "sys.haptic.media=true"
        "sys.haptic.lowPowerMode=true"
        "sys.haptic.onetrack=true"
    )
    for kv in "${props[@]}"; do
        k=${kv%%=*}; v=${kv#*=}
        case $k in
            ro.vendor.*|vendor.*|persist.vendor.*) target=$vb ;;
            ro.odm.*) target=${ob:-$vb} ;;
            *) target=$pp ;;
        esac
        if [[ $vendor_ok -eq 0 && $target != "$pp" ]]; then
            warn "extra props: skipped $k (the base has no $vb)"
            continue
        fi
        set_port_prop "$k" "$v" "$target"
        n=$((n + 1))
    done
    ok "extra props: $n extra props borrowed from CraftyOS RC1.0 applied (EXTRA_PROPS=$EXTRA_PROPS)"
    log "extra props: not included (not recommended or risky in issue yudharn/Porting-HyperOS-Marble#9): privapp=log, debug.*, thermal limit, density 440, hibernate/fast poweron, dpps, display cwb/svi/color mode, ubwc, safemedia bypass, surface_flinger timers, branding"
}

# ------------------------------------------------------------------ AI key entry (issue yudharn/Porting-HyperOS-Marble#6)
# Settings' settings_headers.xml lists an "AI button" row that is removed only when
# SettingsFeatures.SUPPORT_AI_KEY_FUNCTION is false. That flag comes from the donor
# mi_ext cust feature input_shortcut_support_ai_key, which is true there. marble
# (POCO F5) has no AI key, so the row opens a page for hardware that does not exist.
hide_ai_key() {
    local mode=${AI_KEY_FIX,,} f out
    case $mode in
        ""|auto) mode=auto ;;
        true|1|yes) mode=true ;;
        false|0|no|off) log "ai key: disabled (AI_KEY_FIX=$AI_KEY_FIX)"; return 0 ;;
        *) warn "ai key: AI_KEY_FIX '$AI_KEY_FIX' unknown (auto|true|false), using auto"; mode=auto ;;
    esac
    if [[ $mode == auto && $TARGET_DEVICE != marble ]]; then
        log "ai key: auto only applies to marble (TARGET_DEVICE=$TARGET_DEVICE), skipped"
        return 0
    fi
    local found=0
    while IFS= read -r -d '' f; do
        found=$((found + 1))
        if ! out=$(python3 "$SCRIPT_DIR/device_features_unlock.py" --file "$f" \
                       input_shortcut_support_ai_key:bool:false 2>&1); then
            warn "ai key: editing ${f#"$P_FS"/} failed, left unchanged: $out"
            continue
        fi
        while IFS= read -r line; do printf '    %s\n' "$line"; done <<< "$out"
        if grep -qE '<bool[[:space:]]+name="input_shortcut_support_ai_key"[[:space:]]*>false</bool>' "$f"; then
            ok "ai key: input_shortcut_support_ai_key=false in ${f#"$P_FS"/} (marble has no AI key)"
        else
            warn "ai key: ${f#"$P_FS"/} still does not set input_shortcut_support_ai_key=false (the element may use another type), left as is"
        fi
    done < <(find "$P_FS" -type f -path '*/cust_features/device_features.xml' -print0 2>/dev/null)
    if [[ $found -eq 0 ]]; then log "ai key: the donor has no cust_features/device_features.xml, nothing to hide"; fi
}

# ------------------------------------------------------------------ rear screen (issue yudharn/Porting-HyperOS-Marble#7)
# A donor with a second/rear display ships com.xiaomi.subscreencenter. marble has one
# display only, so the app is dead weight (a bound notification listener, a daily
# telemetry alarm, ~19 MB resident) and logs "skip bind: IS_INDEPENDENT_REAR_DEVICE=false".
drop_rear_screen() {
    local d n=0
    # any partition, any of the app/priv-app locations a donor may use
    while IFS= read -r -d '' d; do
        rm -rf "$d"
        ok "rear screen: dropped ${d#"$P_FS"/} (marble has no second display)"
        n=$((n + 1))
    done < <(find "$P_FS" -mindepth 3 -maxdepth 4 -type d -name subscreencenter -print0 2>/dev/null)
    # .../etc/pipeline_infos/com.xiaomi.subscreencenter at any partition depth
    while IFS= read -r -d '' d; do
        rm -rf "$d"
        ok "rear screen: dropped ${d#"$P_FS"/}"
        n=$((n + 1))
    done < <(find "$P_FS" -mindepth 4 -maxdepth 6 -type d \
                  -path '*/etc/pipeline_infos/com.xiaomi.subscreencenter' -print0 2>/dev/null)
    [[ $n -gt 0 ]] || log "rear screen: the donor ships no subscreencenter payload"
}

# ------------------------------------------------------------------ Play Auto Install (PAI/VPA)
# The donor product ships /product/app/PlayAutoInstallStubApp (package
# android.autoinstalls.config.Xiaomi.model). During setup Play Store downloads the
# matching PAI config (replacing the stub with versionCode > 1000) and installs its
# requiredPreload apps (Files, Google Pay, Find My Device, ...) even when
# setupwizard.feature.show_pai_screen_in_main_flow=0 only hides the wizard screen.
# Drop every android.autoinstalls.config.* package folder from the port, plus any
# PlayAutoInstallStubApp folder whose APK manifest cannot be read. The stub alone is
# not enough: Play Store downloads the real config APK; fix_provision_pai_overlay
# blocks the final hold that triggers the installs.
drop_autoinstall_packages() {
    local idx="$WORK/apk_index.tsv" d n=0 pkgs=""
    python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" > "$idx" 2>/dev/null || true
    pkgs=$(awk -F'\t' '$1 ~ /^android\.autoinstalls\.config\./ {print $2}' "$idx" | sort -u || true)
    while IFS= read -r d; do
        [[ -n $d && -d "$P_FS/$d" ]] || continue
        rm -rf "${P_FS:?}/$d"
        ok "autoinstall: dropped $d (Play Auto Install stub/config package)"
        n=$((n + 1))
    done <<< "$pkgs"
    while IFS= read -r -d '' d; do
        rm -rf "$d"
        ok "autoinstall: dropped ${d#"$P_FS"/} (Play Auto Install stub, unreadable manifest)"
        n=$((n + 1))
    done < <(find "$P_FS" -mindepth 3 -maxdepth 6 -type d \
                  \( -path '*/app/PlayAutoInstallStubApp' -o -path '*/priv-app/PlayAutoInstallStubApp' \
                     -o -path '*/data-app/PlayAutoInstallStubApp' \) -prune -print0 2>/dev/null)
    if [[ $n -eq 0 ]]; then
        log "autoinstall: no android.autoinstalls.config.* / PlayAutoInstallStubApp package in the port"
    else
        ok "autoinstall: $n Play Auto Install package(s) removed (PAI/VPA installs prevented)"
    fi
}

# ------------------------------------------------------------------ cell broadcast (issue #3)
# A donor that only ships com.android.cellbroadcastservice (no
# com.android.cellbroadcastreceiver) makes MiuiPhoneUtils throw "Unknown component" and
# emergency alerts cannot arrive. The receiver is a plain privileged app, so the base
# copy (same partition layout) is used when the donor has none.
cellbroadcast_from_base() {
    local mode=${CELLBROADCAST_FROM_BASE,,} pkg=com.android.cellbroadcastreceiver
    local svc=com.android.cellbroadcastservice pid="$WORK/apk_port.tsv" bid="$WORK/apk_base.tsv" rel
    case $mode in
        ""|auto) ;;
        true|1|yes) ;;
        false|0|no|off) log "cellbroadcast: disabled (CELLBROADCAST_FROM_BASE=$CELLBROADCAST_FROM_BASE)"; return 0 ;;
        *) warn "cellbroadcast: CELLBROADCAST_FROM_BASE '$CELLBROADCAST_FROM_BASE' unknown (auto|true|false), using auto" ;;
    esac
    python3 "$SCRIPT_DIR/apk_index.py" "$P_FS" > "$pid" 2>/dev/null || true
    if grep -qxF "$pkg" <(cut -f1 "$pid"); then
        log "cellbroadcast: the donor ships $pkg"; return 0
    fi
    if find "$P_FS" -type f -name '*.apex' -printf '%f\n' 2>/dev/null | grep -qi cellbroadcast; then
        log "cellbroadcast: the donor ships a cell broadcast APEX, the receiver package is not needed from the base"; return 0
    fi
    # a donor with its own receiver under another package name would end up with two
    # receivers for the same broadcasts (duplicate notifications), and the framework
    # still asks for the AOSP component, so only copy when nothing else handles it
    other=$(awk -F'\t' -v p="$pkg" '$1 ~ /cellbroadcastreceiver/ && $1 != p {print $1; exit}' "$pid")
    if [[ -n $other && $mode != true ]]; then
        warn "cellbroadcast: the donor ships $other instead of $pkg; not adding $pkg on top of it (CELLBROADCAST_FROM_BASE=true forces the copy, but expect two receivers then)"
        return 0
    fi
    if ! grep -qxF "$svc" <(cut -f1 "$pid"); then
        warn "cellbroadcast: the donor has neither $svc nor $pkg -> no cell broadcast stack at all, the base receiver alone would not help"
        return 0
    fi
    python3 "$SCRIPT_DIR/apk_index.py" "$B_FS" > "$bid" 2>/dev/null || true
    rel=$(awk -F'\t' -v p="$pkg" '$1 == p {print $2; exit}' "$bid")
    if [[ -z $rel ]]; then
        warn "cellbroadcast: the donor has no $pkg and the base ROM has none either -> emergency alerts will not work"
        return 0
    fi
    rm -rf "${P_FS:?}/$rel"
    mkdir -p "$P_FS/$(dirname "$rel")"
    cp -a "$B_FS/$rel" "$P_FS/$rel"
    ok "cellbroadcast: $pkg from the base ($rel); the donor only had the service, emergency alerts need a device test"
    base_privapp_perms "$rel"
}

# ------------------------------------------------------------------ from base (HyperOS-Port-Python)
# replacements.json + props.py toraidl/HyperOS-Port-Python:
# - bootanimation.zip from the base
# - VoiceTrigger from the base if base Android < 16 and the donor is HyperOS 3+ (donor VoiceTrigger crashes on A15)
# - drop ro.miui.density.primaryscale (UI scale of the donor screen)
# - ro.miui.cust_erofs=0 if the base does not set it (marble cust is not erofs)
files_from_base() {
    local b p d bver pver f n=0
    b="$B_FS/product/media/bootanimation.zip"; p="$P_FS/product/media/bootanimation.zip"
    if [[ -f $b ]]; then mkdir -p "$(dirname "$p")"; cp -f "$b" "$p"; ok "bootanimation.zip from the base"; fi

    bver=$(get_prop "$B_FS/product/etc/build.prop" ro.product.build.version.release); bver=${bver%%.*}
    pver=$(cat "$P_FS/mi_ext/etc/build.prop" "$P_FS/product/etc/build.prop" "$P_FS/system/system/build.prop" 2>/dev/null \
        | sed -n 's/^ro\.mi\.os\.version\.name=//p' | head -n1)
    b=$(find "$B_FS/product" -type d -name VoiceTrigger 2>/dev/null | head -n1 || true)
    if [[ -n $b && ${bver:-0} =~ ^[0-9]+$ && ${bver:-0} -lt 16 && ${pver:-} == OS[3-9]* ]]; then
        while IFS= read -r -d '' d; do rm -rf "$d"; n=$((n + 1)); done < <(find "$P_FS/product" "$P_FS/system_ext" -type d -name VoiceTrigger -print0 2>/dev/null)
        mkdir -p "$P_FS/$(dirname "${b#"$B_FS"/}")"
        cp -a "$b" "$P_FS/${b#"$B_FS"/}"
        ok "VoiceTrigger: from base ${b#"$B_FS"/} (base Android $bver, donor $pver; $n donor copies dropped)"
        if [[ ${b#"$B_FS"/} == */priv-app/* ]]; then base_privapp_perms "${b#"$B_FS"/}"; fi
    fi

    for f in "$P_FS/system/system/build.prop" "$P_FS/system_ext/etc/build.prop" "$P_FS/product/etc/build.prop" "$P_FS/mi_ext/etc/build.prop"; do
        [[ -f $f ]] || continue
        if grep -q '^ro\.miui\.density\.primaryscale=' "$f"; then
            sed -i '/^ro\.miui\.density\.primaryscale=/d' "$f"; log "props: ro.miui.density.primaryscale dropped from ${f#"$P_FS"/}"
        fi
    done
    if [[ -z $(get_prop "$B_FS/product/etc/build.prop" ro.miui.cust_erofs) ]]; then
        set_prop "$P_FS/product/etc/build.prop" ro.miui.cust_erofs 0
        log "props: ro.miui.cust_erofs=0"
    fi
}
