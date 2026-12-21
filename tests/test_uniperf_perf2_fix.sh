#!/usr/bin/env bash
# Regression test for the donor A17 AIDL perf2/uniperf/qnextgen fix:
# scripts/uniperf_perf2_fix.py labels the extracted donor files, adds the
# service contexts and vendor CIL types/rules, and removes the stale
# precompiled policy. Donor images are not needed in the repository; this test
# uses --skip-extract with a synthetic tree.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

fail=0
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then echo "ok: $d"; else echo "FAIL: $d"; fail=1; fi; }

root="$work/b"
mkdir -p "$root"

python3 - "$repo" "$root" <<'PY'
import importlib.util, os, shutil, sys
repo, root = sys.argv[1], sys.argv[2]
spec = importlib.util.spec_from_file_location(
    "uniperf_perf2_fix", os.path.join(repo, "scripts", "uniperf_perf2_fix.py"))
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)

def mk(rel, data=b"x"):
    p = os.path.join(root, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, "wb") as f:
        f.write(data)

# files copied by apply_device_files() from devices/marble/vendor
for rel in ("bin/hw/run-with-libs", "etc/init/uniperf-perf2-qnextgen.rc"):
    src = os.path.join(repo, "devices", "marble", "vendor", rel)
    dst = os.path.join(root, "vendor", rel)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copyfile(src, dst)
    os.chmod(dst, 0o755 if rel.startswith("bin/") else 0o644)

# files normally extracted from donor vendor/odm
for rel in m.VENDOR_COPY:
    mk(m.vendor_target(rel))
for rel in m.ODM_COPY:
    mk("odm" + rel)
for libdir, _ in m.PRIVATE_LIB_DIRS:
    mk(libdir + "/libdummy.so")

# Marble base perf configs + donor fixtures consumed by
# apply_perf_config_overrides(). Real builds parse the full stock files and
# donor vendor/odm copies; the fixtures keep this test focused and fast.
mk("vendor/etc/perf/perfboostsconfig.xml", b"""<?xml version="1.0" encoding="utf-8"?>
<BoostConfigs><PerfBoost>
  <Config Id="0x00001082" Type="1" Enable="true" Timeout="400" Target="ukee" Resources="0x1082, 1" />
  <Config Id="0x00001082" Type="2" Enable="true" Timeout="400" Target="ukee" Resources="0x1082, 2" />
  <Config Id="0x00001080" Type="1" Enable="true" Target="ukee" Resources="0x1080, 1" />
  <Config Id="0x00001080" Type="4" Enable="true" Timeout="80" Target="ukee" Resources="0x1080, 4" />
  <Config Id="0x00001087" Type="1" Enable="true" Timeout="0" Target="ukee" Resources="0x1087, 1" />
  <Config Id="0x00001086" Enable="true" Target="ukee" Resources="0x1086, 1" />
  <Config Id="0x00001083" Enable="true" Timeout="400" Resources="0x1083, 1" />
  <Config Id="0x00001081" Type="3" Enable="true" Timeout="15000" Target="ukee" Resources="0x1081, 3" />
  <Config Id="0x00001081" Type="6" Enable="true" Timeout="2000" Target="ukee" Resources="0x1081, 6" />
  <Config Id="0x00001099" Type="0" Enable="true" Timeout="2000" Target="ukee" Fps="60" Resources="0x1099, 60" />
  <Config Id="0x00001099" Type="0" Enable="true" Timeout="2000" Target="ukee" Fps="120" Resources="0x1099, 120" />
</PerfBoost></BoostConfigs>
""")
mk("vendor/etc/perf/perfboostselection.xml", b"""<?xml version="1.0" encoding="utf-8"?>
<BoostConfigs>
    <PerfBoost>
        <Config Id="0x00001081" Type="1" Enable="true" Timeout="600" Target="ukee"
                Resources="0x1081, 1" Applist="com.android.settings" />
        <Config Id="0x00001080" Type="2" Enable="true" Target="ukee" Fps="60"
                Resources="0x1080, 60" Applist="com.miui.home" />
        <Config Id="0x00001080" Type="2" Enable="true" Target="ukee" Fps="120"
                Resources="0x1080, 120" Applist="com.miui.home" />
    </PerfBoost>
</BoostConfigs>
""")
mk("vendor/etc/perf/perfconfigstore.xml", b"""<?xml version="1.0" encoding="utf-8"?>
<PerfConfigs>
</PerfConfigs>
""")
mk("vendor/etc/perf/commonsysnodesconfigs.xml", b"""<?xml version="1.0" encoding="utf-8"?>
<ResourceConfigs><PerfResources>
  <SysNode Idx="0x1C" Node="/data/vendor/lm/" />
</PerfResources></ResourceConfigs>
""")
mk("vendor/etc/perf/targetsysnodesconfigs.xml", b"""<?xml version="1.0" encoding="utf-8"?>
<ResourceConfigs><PerfResources>
  <SysNode Idx="0x14" Node="/sys/class/drm/card0-sde-crtc-0/measured_fps" />
</PerfResources></ResourceConfigs>
""")
mk("vendor/etc/perf/thermalbreakboostconfig.xml", b"""<?xml version="1.0" encoding="utf-8"?>
<ThermalBreakConfigs><PerfhintBreak>
  <Config Id="0x00001081" Type="1" Scence="0">
    <Breakinfo Temperature="25000"
      Target0="boost:1 cpu0:3225600 cpu3:3225600 cpu6:4377600 cpumask:ff"
      Target1="boost:1 cpu0:3225600 cpu3:3225600 cpu6:4377600 cpumask:ff"
      Target2="boost:1 cpu0:3225600 cpu3:3225600 cpu6:4377600 cpumask:ff"/>
  </Config>
</PerfhintBreak></ThermalBreakConfigs>
""")
mk("odm/etc/UniperfHintMapsConfig.xml", b"""<?xml version="1.0" encoding="UTF-8"?>
<BoostConfigs>
    <HintConfig hintid="0x00001086"  hinttype ="1" >
        <Platform target="xring" hintid="214" timeout="-1" />
    </HintConfig>
    <HintConfig hintid="0x00001081"  hinttype ="107" >
        <Platform target="xring" hintid="6" timeout="-1" />
    </HintConfig>
</BoostConfigs>
""")

# base configs in the normalized (post-configfix) format
mk("config/vendor_fs_config", b"/ 0 0 0755\nvendor/lib64 0 0 0755\n")
mk("config/vendor_file_contexts", b"/ u:object_r:vendor_file:s0\n")
mk("config/odm_fs_config", b"/ 0 0 0755\n")
mk("config/odm_file_contexts", b"/ u:object_r:vendor_file:s0\n")
mk("vendor/etc/selinux/vendor_file_contexts", b"/vendor/bin/hw/vendor\\.qti\\.hardware\\.perf-hal-service u:object_r:vendor_hal_perf_default_exec:s0\n")
mk("vendor/etc/selinux/vendor_service_contexts", b"# vendor service contexts\n")
mk("vendor/etc/selinux/vendor_sepolicy.cil", b"(type vendor_hal_perf_default)\n")
mk("odm/etc/selinux/precompiled_sepolicy")
mk("odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256")
PY

if ! python3 "$repo/scripts/uniperf_perf2_fix.py" "$root" --skip-extract >"$work/first.out" 2>&1; then
    cat "$work/first.out" >&2
    exit 1
fi
check "helper succeeds" test -s "$work/first.out"

check "perf2 binary fs_config entry" \
    grep -qx 'vendor/bin/hw/vendor.qti.hardware.perf2-hal-service 0 2000 0755' "$root/config/vendor_fs_config"
check "qnextgen launcher copy created and executable" \
    test -x "$root/vendor/bin/hw/run-with-libs-qesd"
check "qnextgen binary fs_config entry" \
    grep -qx 'vendor/bin/hw/qnextgen-api-fwk-mgr 0 2000 0755' "$root/config/vendor_fs_config"
check "private library dir fs_config entry" \
    grep -qx 'vendor/qnextgen/lib64 0 0 0755' "$root/config/vendor_fs_config"
check "private library fs_config entry" \
    grep -qx 'vendor/uniperf-perf2/lib64/libdummy.so 0 0 0644' "$root/config/vendor_fs_config"
check "perf2 binary gets vendor_hal_perf_default_exec" \
    grep -qxF '/vendor/bin/hw/vendor\.qti\.hardware\.perf2-hal-service u:object_r:vendor_hal_perf_default_exec:s0' \
    "$root/config/vendor_file_contexts"
check "qnextgen binary gets vendor_hal_qesdhal_default_exec" \
    grep -qxF '/vendor/bin/hw/qnextgen-api-fwk-mgr u:object_r:vendor_hal_qesdhal_default_exec:s0' \
    "$root/config/vendor_file_contexts"
check "private library gets vendor_file" \
    grep -qxF '/vendor/qnextgen/lib64/libdummy\.so u:object_r:vendor_file:s0' \
    "$root/config/vendor_file_contexts"
check "ODM config gets vendor_configs_file" \
    grep -qxF '/odm/etc/MispeedDeviceConfig\.json u:object_r:vendor_configs_file:s0' \
    "$root/config/odm_file_contexts"
check "ODM fs_config entry added" \
    grep -qx 'odm/etc/UniperfHintMapsConfig.xml 0 0 0644' "$root/config/odm_fs_config"

# Marble ukee perf config generation/adaptation.
check "marble selection override block added" \
    grep -q 'marble ukee config overrides v3' "$root/vendor/etc/perf/perfboostselection.xml"
check "0x1099/65535 selection uses stock 120fps resources" \
    grep -q 'Resources="0x1099, 120"' "$root/vendor/etc/perf/perfboostselection.xml"
check "0x11a0/11 selection resources adapted to marble" \
    grep -q 'Resources="0x40c00000, 0x5, 0x42804000, 6, 0x42808000, 0x2"' \
    "$root/vendor/etc/perf/perfboostselection.xml"
check "ukee WLC property added to perfconfigstore" \
    grep -q 'ro.vendor.perf.enable.wlclite" Value="true" Target="ukee"' \
    "$root/vendor/etc/perf/perfconfigstore.xml"
check "thermalbreak config adapted to marble clusters" \
    bash -c "grep -q 'cpu0:1804800 cpu4:2496000 cpu7:2918400' '$root/vendor/etc/perf/thermalbreakboostconfig.xml' && ! grep -q 'cpu3:' '$root/vendor/etc/perf/thermalbreakboostconfig.xml' && ! grep -q 'cpu6:' '$root/vendor/etc/perf/thermalbreakboostconfig.xml'"
check "targetsysnodes drm path adapted to marble" \
    bash -c "grep -q '/sys/class/drm/sde-crtc-0/measured_fps' '$root/vendor/etc/perf/targetsysnodesconfigs.xml' && ! grep -q 'card0-sde-crtc-0' '$root/vendor/etc/perf/targetsysnodesconfigs.xml'"
check "commonsysnodes WLC database node present" \
    grep -q '/data/vendor/lm/' "$root/vendor/etc/perf/commonsysnodesconfigs.xml"
check "UniperfHintMaps qcom mappings added" \
    bash -c "grep -q 'target=\"qcom\" hintid=\"0x00001086\"' '$root/odm/etc/UniperfHintMapsConfig.xml' && grep -q 'target=\"qcom\" hintid=\"0x00001081\" timeout=\"-1\" hinttype=\"107\"' '$root/odm/etc/UniperfHintMapsConfig.xml'"
check "MispeedDeviceConfig uses marble frequencies" python3 - "$root/odm/etc/MispeedDeviceConfig.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
assert d["cpufreq"]["little_core_value"][0] == 1804
assert d["cpufreq"]["big_core_value"][0] == 2496
assert d["cpufreq"]["prime_core_value"][0] == 2918
assert d["gpufreq"] == [0, 2, 4]
assert d["ddrfreq"]["values"] == [3196000, 2736000, 2092000]
PY
check "new perf config fs_config entries labelled 0644" \
    bash -c "for f in perfboostselection.xml perfconfigstore.xml commonsysnodesconfigs.xml targetsysnodesconfigs.xml thermalbreakboostconfig.xml; do grep -qx \"vendor/etc/perf/\$f 0 0 0644\" '$root/config/vendor_fs_config' || exit 1; done"
check "new perf config file_contexts entries labelled" python3 - "$root/config/vendor_file_contexts" <<'PY'
import sys
t = open(sys.argv[1], encoding="utf-8").read()
for f in ("perfboostselection.xml", "perfconfigstore.xml",
          "commonsysnodesconfigs.xml", "targetsysnodesconfigs.xml",
          "thermalbreakboostconfig.xml"):
    pat = "/vendor/etc/perf/" + f.replace(".", "\\.") + " u:object_r:vendor_configs_file:s0"
    assert pat in t, pat
PY
check "runtime file_contexts labels thermalbreak config" \
    grep -qF '/(vendor|system/vendor)/etc/perf/thermalbreakboostconfig\.xml u:object_r:vendor_configs_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"

check "runtime file_contexts labels qesdk data dir" \
    grep -qF '/data/vendor/qesdk(/.*)? u:object_r:vendor_data_file:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "runtime file_contexts labels launcher copy" \
    grep -qF '/(vendor|system/vendor)/bin/hw/run-with-libs-qesd u:object_r:vendor_hal_qesdhal_default_exec:s0' \
    "$root/vendor/etc/selinux/vendor_file_contexts"
check "service context for SnapdragonServices" \
    grep -qE '^vendor\.qti\.snapdragonServices\.ISnapdragonServices/default +u:object_r:vendor_hal_snapx_service:s0$' \
    "$root/vendor/etc/selinux/vendor_service_contexts"
check "service context for perf2" \
    grep -qE '^vendor\.qti\.hardware\.perf2\.IPerf/default +u:object_r:hal_perf2_service:s0$' \
    "$root/vendor/etc/selinux/vendor_service_contexts"
check "service context for uniperf" \
    grep -qE '^vendor\.xiaomi\.hardware\.uniperf\.IUniperf/default +u:object_r:hal_uniperf_service:s0$' \
    "$root/vendor/etc/selinux/vendor_service_contexts"
check "service context for qesdhalaidl" \
    grep -qE '^vendor\.qti\.qesdhalaidl\.IQesdhal/default +u:object_r:vendor_hal_qesdhalaidl_service:s0$' \
    "$root/vendor/etc/selinux/vendor_service_contexts"

check "CIL declares new service types" \
    grep -qxF '(type hal_uniperf_service)' "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL adds new types to service_manager_type" \
    grep -qxF '(typeattributeset service_manager_type (hal_uniperf_service hal_perf2_service vendor_hal_snapx_service vendor_hal_qesdhalaidl_service))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL allows perf2 registration" \
    grep -qxF '(allow vendor_hal_perf_server hal_perf2_service (service_manager (add find)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL allows qesdhal launcher exec" \
    grep -qxF '(allow vendor_hal_qesdhal_default vendor_hal_qesdhal_default_exec (file (execute_no_trans)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "CIL allows qesdhal data dir" \
    grep -qxF '(allow vendor_hal_qesdhal_default vendor_data_file (dir (search read open getattr add_name remove_name write)))' \
    "$root/vendor/etc/selinux/vendor_sepolicy.cil"
check "base qesdk-manager rc disabled" \
    grep -q 'Disabled' "$root/vendor/etc/init/qesdk-manager.rc"
check "precompiled policy removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy"
check "precompiled sha marker removed" \
    test ! -e "$root/odm/etc/selinux/precompiled_sepolicy.plat_sepolicy_and_mapping.sha256"

# idempotent: a second run does not duplicate entries
python3 "$repo/scripts/uniperf_perf2_fix.py" "$root" --skip-extract >"$work/second.out" 2>&1
check "second run reports prepared" grep -q 'already prepared' "$work/second.out"
check "service contexts not duplicated" \
    test "$(grep -c 'vendor.qti.hardware.perf2.IPerf/default' "$root/vendor/etc/selinux/vendor_service_contexts")" -eq 1
check "CIL rule not duplicated" \
    test "$(grep -c 'allow vendor_hal_perf_server hal_perf2_service' "$root/vendor/etc/selinux/vendor_sepolicy.cil")" -eq 1
check "fs_config entry not duplicated" \
    test "$(grep -c '^vendor/bin/hw/qnextgen-api-fwk-mgr ' "$root/config/vendor_fs_config")" -eq 1

# missing donor images: skip cleanly and remove the staged service rc
root2="$work/c"
mkdir -p "$root2/vendor/etc/init"
printf 'service dummy\n' > "$root2/vendor/etc/init/uniperf-perf2-qnextgen.rc"
check "missing donor images skip cleanly" \
    python3 "$repo/scripts/uniperf_perf2_fix.py" "$root2" --donor-vendor "$work/nope.img" --donor-odm "$work/nope2.img"
check "skip removes staged service rc" \
    test ! -e "$root2/vendor/etc/init/uniperf-perf2-qnextgen.rc"

# repo artifacts
check "launcher binary is executable and ELF" python3 - "$repo" <<'PY'
import os, sys
p = os.path.join(sys.argv[1], "devices/marble/vendor/bin/hw/run-with-libs")
assert os.access(p, os.X_OK)
with open(p, "rb") as f:
    assert f.read(4) == b"\x7fELF"
PY
check "service rc starts all three donor services" \
    bash -c "grep -q '^service qnextgen-api-fwk-mgr ' '$repo/devices/marble/vendor/etc/init/uniperf-perf2-qnextgen.rc' && \
             grep -q '^service perf2-hal-1-0 ' '$repo/devices/marble/vendor/etc/init/uniperf-perf2-qnextgen.rc' && \
             grep -q '^service uniperf_halservice ' '$repo/devices/marble/vendor/etc/init/uniperf-perf2-qnextgen.rc'"
check "no donor binaries stored in the repository" \
    bash -c "! find '$repo/devices/marble' -type f \( -name 'vendor.qti.hardware.perf2-hal-service' -o -name 'vendor.xiaomi.hardware.uniperf-service' -o -name 'qnextgen-api-fwk-mgr' -o -name '*.so' \) | grep -q ."

exit "$fail"
