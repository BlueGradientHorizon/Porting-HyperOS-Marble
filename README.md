# HyperOS Port for POCO F5 (marble)

> **About this repository:** This project started as a fork of [yudharn/Porting-HyperOS-Marble](https://github.com/yudharn/Porting-HyperOS-Marble), but I decided to continue development independently. My goal is clean ROM ports that contain only the fixes needed for proper operation and minor non-invasive modifications (props, removal of unwanted apps); everything else users can apply themselves with modules. The upstream project moved in a different direction — it added a license addendum restricting forks that remove its branding, bundled modified apps (including system apps), and build-time bytecode patching of the framework and services — which I do not want in this project. The hard fork was made from commit [`af3d1b37db82ed4845745c879e24f7339327e528`](https://github.com/yudharn/Porting-HyperOS-Marble/commit/af3d1b37db82ed4845745c879e24f7339327e528), because the very next commit (`e2c45109bf3bc1aad7094f48184c4667d42fad42`) changed the license by adding that branding condition. That condition applies only from that commit onward, so the code forked here was taken under the plain MIT license in effect at `af3d1b3`, and technically everything was done correctly. Many thanks to the upstream author: their repository was an excellent starting point.

This repo is a GitHub Actions workflow that quick-ports HyperOS from other Xiaomi phones to the POCO F5 (marble). Everything runs on GitHub's runners, so you don't need a beefy PC or a Linux box at home. You paste the ROM links, hit Run, wait about 30 minutes, and download the zip.

The output is a zip you can install straight from OrangeFox. Its contents and layout follow the xiaomi.eu ROM on purpose.

> **This is still a TEST build.** The workflow runs and the zip gets built, but porting across Android versions always carries a risk of bootloops or broken features. Back up anything important first, and make sure you know how to get back to your previous ROM.

### Development workflow

All fixes are developed on the `untested` branch first. Only after a fix is verified on a real device is `untested` rebased onto `main` and merged into `main`; `main` is the stable branch.

### Before you start

- A POCO F5 (marble) with an unlocked bootloader and a working custom recovery (OrangeFox or TWRP).
- A base ROM whose firmware anti-rollback is not older than the phone's (`fastboot getvar anti` -> `device_anti` input).
- A way back: the official marble fastboot ROM (MiFlash) or a full backup, in case the port does not boot.

## How it works

In short, the ported ROM is put together from two ROMs:

- **Base (marble):** the xiaomi.eu marble ROM. Everything tied to the hardware comes from here: firmware, `vendor`, `odm`, `vendor_dlkm`, `vendor_boot`, `dtbo`.
- **Donor:** HyperOS from another phone, e.g. the REDMI K90 (annibale) on Android 17. The UI and the system come from here: `system`, `system_ext`, `product`, `mi_ext`.

After merging them, `scripts/port.sh` patches the parts that usually stop a port from booting:

- **Props:** build.prop is adjusted for marble (codename, model, density, and the audio/bluetooth/etc. props from the base).
- **Device files:** `device_features`, `displayconfig`, the device overlays and MiuiCamera are taken from marble, not the donor (the camera is then replaced by the `camera_apk_url` input, see **Camera from URL** below). The camera's privileged-permission allowlist from marble is copied along with it, otherwise system_server can refuse to boot.
- **More pieces from marble** (the same list [toraidl/hyperos_port](https://github.com/toraidl/hyperos_port) uses): the framework, MIUI framework, Settings, biometric and telephony overlays, which carry the brightness range, camera cutout, rounded corners and fingerprint sensor position, plus MiSound (audio effects tied to the vendor Dolby HAL) and the face unlock app.
- **Updater removed:** the donor's updater app would offer OTAs built for another phone, and installing one on marble can brick it.
- **From [HyperOS-Port-Python](https://github.com/toraidl/HyperOS-Port-Python):** the carrier config and SystemUI device overlays, bootanimation, and on an Android 15 base with a HyperOS 3 donor, marble's VoiceTrigger (the donor one crashes there). `ro.miui.density.primaryscale` is dropped and `ro.miui.cust_erofs` is set. If the overlay still points AOD at `com.miui.aod`, it is redirected to the doze service in the donor's SystemUI.
- **xiaomi.eu donors:** `device_info.json` comes from the base ROM so the About phone page matches marble.
- **Anti-rollback:** the zip flashes the base ROM firmware. Run `fastboot getvar anti` on the phone and put the number in the `device_anti` input; if it is higher than the base ROM's anti value the build fails instead of risking a brick. Left empty, the check is skipped. If the base zip does not expose its anti value (xiaomi.eu recovery zips usually don't), the build only warns, so compare the numbers manually.
- **VINTF:** the marble vendor is FCM level 6 (Android 12), which Android 17 no longer knows about. The script copies `compatibility_matrix.6.xml` from the base system into `/system/etc/vintf/` of the port (that's the framework side, the VINTF files in `/vendor` and `/odm` are left untouched). It also checks the other direction, making sure everything the vendor's matrix asks for is provided by the framework.
- **VNDK:** the VNDK v32 APEX is copied from the base into `/system_ext/apex`, and `vendor-ndk 32` is declared in a framework manifest fragment, since newer Android donors don't ship either anymore.
- **Linker:** every library the vendor/odm binaries need is checked one by one, and the result shows up in the log.
- **64-bit-only donors:** if the donor ships no 32-bit libs (`ARCH64_FIX=auto` checks `system/lib` and the ABI list), the 64-bit port guide is applied on top of the marble 64-32 vendor: `linker`/`linker_asan` and `vold` from the base (the donor's own `vold`/`vold_prepare_subdirs` are kept when the donor is a newer Android than the base, since an older `vold` dies under the newer `vold.rc` `reboot_on_failure`), odm/vendor ABI + zygote props, media omx rc/HAL removed, mediaserver import fixed. With the default `arch64_runtime=auto` the base 32-bit `linker` + libs are also overlaid into `/system` as real files (the donor 64-bit runtime APEX itself is kept untouched); APEX lib entries that are symlinks into `/system/lib` are resolved against the base `system/lib` copy instead of overwriting it with self-referential symlinks. Donors that are still 64-32 are left alone. Untested on real hardware.
- **fstab and vbmeta:** `/data` encryption is removed (in `vendor/etc/fstab.qcom` and in the first-stage fstab inside `vendor_boot`), the partitions in `ext4_partitions` are mounted rw, and verity is disabled in `vbmeta` and `vbmeta_system`.
- **Stock Gboard (always installed, no workflow input/toggle):** stock Gboard (`com.charlie.android.inputmethod.latin`) is installed as a system keyboard from the `Yudharmdn/boot-melt-rebase` release link hardcoded in `scripts/port.sh`; the URL is checked in stage 0, native libs are extracted next to the APK, and duplicate folders with the same package are removed. With no other keyboard left, Gboard becomes the default on its own. The Chinese keyboards (Sogou, Baidu, iFlytek) are still removed.
- **Google apps from the base:** if the donor has no Play Services, GSF or Play Store (typical for China ROMs), they are copied from the base ROM's product partition (`GMS_FROM_BASE=auto`, `GMS_SCOPE=core`). If the donor already has them, nothing is copied. A GMS Core shipped in the donor's `com.google.android.gmssystem` APEX (Android 17 global ROMs, e.g. `product/apex/com.google.android.gmssystem.prodvic.apex`) counts as installed, so the older base GMS is not copied over it (and does not shadow the APEX package as a duplicate).
- **Chrome when the donor has no browser:** the debloat list removes Xiaomi's browser, so if nothing browser-like is left, Chrome is installed (`BROWSER_FALLBACK=auto`). It comes from `CHROME_APK` (a link to the APK, or to an `.apkm`/`.apks`/`.xapk` bundle, installed with all its splits), or from the base ROM when that is empty. Chrome only works with a Trichrome library of exactly the same version as the one in the donor, so the build compares them first. On a mismatch Chrome is skipped and the log prints the version the donor provides, so you can pick a matching Chrome.
- **Broken Google static overlays:** `GoogleExtServicesConfigOverlay.apk` and `ModuleMetadataGoogleOverlay.apk` are dropped when the GMS package they point at (`com.google.android.ext.services`, `com.google.android.modulemetadata`) is not installed in the ROM. The donor's sminus packages do not satisfy them, and the stale overlay kills system_server before zygote (see **Google static overlays** below).
- **Static overlay signatures:** Android 16/17 PackageManager rejects static RROs that are unsigned or carry only a v1 signature (`No APK Signature Scheme v2 signature`). The base A15 marble overlays (e.g. `MiuiFrameworkResOverlay.apk`) and some donor overlays (e.g. `mi_ext/product/overlay/AICoreConfigOverlay-release-unsigned.apk`) are v1-only or unsigned. Preinstalled overlays on `product`/`mi_ext` accept the port test key even though it differs from the target certificate (the certificate check applies only to non-preloaded overlays), so the build re-signs every static overlay in `product/overlay` and `mi_ext/product/overlay` that lacks an APK Signing Block (v2/v3); overlays that are already signed are left untouched. `apksigner`'s v4 `.idsig` sidecars are removed and must not be shipped: with an `.idsig` next to a system overlay, PackageManager tries APK Signature Scheme v4, fs-verity measurement fails on the image (`EACCES`), and the overlay is dropped from the scan.
- **A17 rounded-corner screen masks:** `MiuiSystemUI` draws the screen corner masks (`RoundCornerTop` / `RoundCornerBottom`) only when `bool/support_round_corner=true` (static path; `support_prop_round_corner` selects the dynamic `sys.display.rounded_corner_type` path). The donor A17 SystemUI defaults both to `false` and the donor's own `DevicesOverlay.apk` enables them, but the port replaces that overlay with the marble A15 one, which only has the obsolete `bool/new_round_corner_size` (its `screen_round_corner_*` PNGs and `new_round_height_*` dimens are used as-is). Without the flags `ScreenDecorations` never creates the mask windows, so the launcher open animation rounds the app window to the 90 px `DisplayInfo` corners while the actual smooth marble corner mask is larger, and the background flashes as dark corners. `fix_round_corner_overlay` adds `support_round_corner=true` and `support_prop_round_corner=false` (values + public ids) to `product/overlay/DevicesOverlay.apk` and re-signs it with the port test key.
- **MIUI framework overlay / idmap policy:** `MiuiFrameworkResOverlay.apk` keeps the donor Android 17 APK as the shell (manifest/resource table compatible with the donor `framework-ext-res.apk`), but every value from the marble base overlay is merged into it by `type/name` (all base values are preserved; base-only resources are appended, donor-only ones kept). The build also patches `libmiui_runtime.so` (`signature` -> `public` idmap policy) and force re-signs the MIUI overlays from its hardcoded idmap list with the port test key. Without this, zygote creates their idmaps with policy `0x19` (`public|product|signature`), OMS rewrites them with `0x09` because the test key differs from the Xiaomi framework key, and Android 17 `ResourcesManager` skips WebView shared-library assets (`Skip appending shared library asset paths...`), making GMS/WebView fail with `Package not found: com.google.android.webview`. `framework-ext-res.apk` itself is not re-signed.
- **SetupWizard PAI/VPA (Play Auto Install):** `setupwizard.feature.show_pai_screen_in_main_flow=0` only hides the "More apps" wizard screen. Play Store still installs its required preload apps (e.g. Files, Google Pay, Find My Device) because GoogleRestore's `finish_restore` step and SetupWizard's `final_hold` step bind `PlaySetupServiceV2.runFinalHold`, which starts `VpaService` with the server's preload list; the local `android.autoinstalls.config.*` stub is replaced by a downloaded config APK. The real wizard flow scripts are not in `com.google.android.setupwizard` but in `com.android.provision` (`Provision.apk`, `res/raw/wizard_script_*.xml`, loaded as `android.resource://com.android.provision/raw/...`), so the build generates a static RRO `product/overlay/ProvisionPaiFix.apk` (package `com.magicporter.paifix`, target `com.android.provision`, targetSdk 37) that drops `wizard:uri` from the `finish_restore`, `final_hold`, `usb_migration_final_hold` and `final_hold_before_work_setup` actions; those steps become no-ops, `runFinalHold` is never called and nothing is auto-installed. The build also drops every `android.autoinstalls.config.*` package folder and any `PlayAutoInstallStubApp` stub from the port. GoogleRestore stays installed, and SetupWizard/Play Store APKs are not modified. A deferred PAI notification after setup (a separate Play Store hygiene job that only offers the apps) is not triggered by these scripts.
- **Camera from URL:** the camera is replaced by `camera_apk_url` (`APPS_FROM_URL=false` turns this off). The app folder is found by package name and replaced completely, the native libs are extracted next to the APK, and for privileged apps a permission allowlist is generated from the APK, so a newer version can't crash system_server on boot. This runs after debloat and after the `devices/` files, so it wins over both (and over the camera taken from marble). If the package inside the APK isn't the expected one, the donor app is left alone.
- **device_features unlock:** a few extra features are switched on in `marble.xml` and `marblein.xml` (smart FPS at the highest refresh rate, default eye-care mode, AOD fullscreen/always-on). Use the `unlock_features` input to change the list, or `none` to turn it off.
- **Debloat:** unneeded apps are removed based on `debloat_packages.txt`.
- **kernel, modules, dtb and dtbo:** `melt_url` expects a direct URL/path to a Melt-like AnyKernel3 installer zip (`anykernel.sh`, `Image.7z`, `_modules_hyperos.7z`, `_dtb.7z`, e.g. `Melt-marble-*-multi.zip`; legacy `bs_patches/ksu.p` is ignored); the default points to the `Melt-marble-v5.3-multi.zip` release asset, and any other source can be pasted instead. Empty keeps the stock marble kernel, modules, dtb and dtbo. The script takes the plain `Image` from `Image.7z`, repacks the base `boot.img` around that kernel, replaces the `vendor_boot` ramdisk `lib/modules` with `_vendor_boot_modules` and the `vendor_boot` dtb with the installer `dtb` (copying the stock Ukee GPU pwrlevels table like the AK3 installer), replaces `vendor_dlkm`'s `lib/modules` (plus the module metadata) with `_vendor_dlkm_modules`, and replaces `dtbo.img` with `dtbo-0.img` for the Xiaomi display HAL (or `dtbo-1.img` for OSS/non-Xiaomi display HAL). With `include_kernelsu=true` (default) KernelSU is added in the supported **LKM mode** using the official `ksud boot-patch` host tool (`KernelSU v3.3.2`, KMI `android12-5.10`): `kernelsu.ko` + `ksuinit` are injected into the `boot.img` ramdisk while the kernel Image stays plain; legacy GKI `bs_patches/ksu.p` patching is not used. The same build bakes the official aarch64 Android `ksud` into `/system/bin/ksud` and imports a small `ksu-bootstrap.rc` at the end of `init.rc`; on `post-fs-data` it copies `ksud` to `/data/adb/ksud` (`0755`, `root:root`, `ksu_file`) before KernelSU's appended `ksud post-fs-data`, so `su` with `allow_shell=1` (`debug_adb=true`) and KernelSU modules work from the first boot after a data wipe without installing/launching the manager. HyperOS defaults of the installer are applied (battery charger module variant matching the base modem adsp2 firmware, Xiaomi `MI-zram`/`MI-zsmalloc`, `fix_battery_usage=y` when the QTI health HAL is present). The build verifies `SHA1_STOCK` from `anykernel.sh` and that the kernel is still the same 5.10 series as the base. The Melt kernel provides `epoll_pwait2` (5.10 backport) required by Android 17 donors. If the screen or touch is dead after boot, look for `disagrees about version` or `version magic` in `dmesg`.

## What's inside the zip

```
META-INF/                 installer (from xiaomi.eu with INSTALLER=base, generated by the script with INSTALLER=ours)
images/abl.img ... xbl_ramdump.img   marble firmware
images/boot.img           kernel (Image from the melt_url installer, stock marble if the input is empty)
images/vendor_boot.img    patched (fstab + Melt vendor_boot modules and dtb from the installer)
images/dtbo.img           dtbo-0/dtbo-1 from the melt_url installer (stock marble if the input is empty)
images/vbmeta.img, vbmeta_system.img
images/cust.img
images/super.img          the whole super partition as one raw image
```

A few things are done this way on purpose:

- **recovery.img is not included**, so the OrangeFox on your phone stays untouched.
- **super is one file.** The xiaomi.eu installer normally writes super from 9 sparse chunks; here it is a single raw `images/super.img` streamed straight to the partition. `SUPER_SINGLE: "false"` brings back the chunks.
- **The installer only flashes.** Any format or wipe command in META-INF is neutralized during the build, and if one somehow slips through, the build fails on purpose. The generated `super` write is wrapped in `ifelse(..., abort(...))`, so a damaged zip stops the install with a clear error instead of reporting success after writing `super` only partially.

## Building

1. Fork or clone this repo.
2. Open the **Actions** tab, pick **Port HyperOS -> marble (Recovery)**, and click **Run workflow**.
3. Fill in the inputs:

| Input | What to put there |
|---|---|
| `base_rom_url` | link to the xiaomi.eu marble zip (sourceforge). Required (no default). It has to be the recovery zip, since its META-INF is reused as the installer |
| `port_rom_url` | link to the donor's full OTA zip (the one with `payload.bin` inside) |
| `super_size` | `9663676416` (marble's super size, leave it as is) |
| `device_anti` | `fastboot getvar anti` on the phone (a number). Empty = skip the check. If the base ROM's anti is lower than the phone's, the build fails instead of flashing older firmware |
| `ext4_partitions` | default `system system_ext mi_ext vendor odm vendor_dlkm`: these partitions are EXT4 and can be edited directly on the phone. Anything not listed becomes EROFS (read-only). `vendor_dlkm` is rebuilt from the base as EXT4 too. `product` is left out because as EXT4 it alone is ~4.9 GB and super does not fit; add it if you really need product rw, but then you must debloat or drop another partition. If a donor does not fit, the build fails with a message instead of silently switching to EROFS (see *When the super partition is full* below) |
| `installer` | `ours` (default) builds the installer from the script and also works with a fastboot ROM or an OTA zip base. `base` reuses the META-INF from the base ROM, so the base must be a recovery zip (xiaomi.eu) |
| `arch64_runtime` | `auto` (default) auto-detects a 64-bit-only donor (abilist without `armeabi-v7a` and/or empty `system/lib`) and, when detected, directly runs the whole 64-bit process including the experimental 32-bit runtime overlay: keep the donor 64-bit runtime but overlay the base 32-bit linker + libs into `/system` so the base 32-bit vendor HALs can run. `off` keeps the donor runtime untouched (32-bit runtime warnings are expected). `base32` forces the overlay on. Not tested on a device yet |
| `shared_lib_fix` | Android 17's strict `multiArch` ABI check rejects a donor APK that declares `multiArch=true` but only ships 64-bit native libs on the 64-32 marble target. Such an APK (e.g. `com.xiaomi.continuity.sdkapp`) is not scanned, so packages that require its shared library lose all their libraries (`com.android.phone` then crashes on `ExtTelephonyManager`). `auto` (default) adds a legacy `<library>` mapping for API 37+ donors, `true` always, `false` off |
| `iorapd` | `persist.sys.stability.PrereadEnable` in the donor product props. `auto` (default) forces it to `false` for Android 17 donors because `iorapd` needs `/dev/iorap_dev`, which the marble 5.10 kernel does not provide (otherwise it crash-loops every ~5 s). `keep` keeps the donor value, `off` forces `false` for any donor |
| `material_props` | HyperOS 4 **Advanced textures** / **Visual style** props (`persist.sys.background_blur_*`, `bionic_material`). `auto` (default) sets them for Android 16+ donors when the base vendor supports background blur, `true` always, `false` off |
| `extra_props` | a set of extra props borrowed from the CraftyOS RC1.0 reference build (issue yudharn/Porting-HyperOS-Marble#9): `true` (default) applies the safe subset (scheduler/minfree, perf HAL/input boost, audio HIFI/offload, haptics), `off` keeps them out. Props marked not recommended or risky are never added |
| `melt_url` | Direct URL/path to a Melt-like AnyKernel3 kernel installer zip (with `anykernel.sh`, `Image.7z`, `_modules_hyperos.7z`, `_dtb.7z`; legacy `bs_patches/ksu.p` is ignored). Default = `https://github.com/BlueGradientHorizon/android_kernel_xiaomi_marble/releases/download/Melt-marble-v5.3/Melt-marble-v5.3-multi.zip`; any other source URL/path works too; empty = stock marble kernel, modules, dtb and dtbo from the base ROM. The Melt kernel provides `epoll_pwait2` (5.10 backport) for Android 17 donors |
| `include_kernelsu` | `true` (default) = add KernelSU in LKM mode via official `ksud boot-patch` (`kernelsu.ko` + `ksuinit` in `boot.img` ramdisk, KMI `android12-5.10`, plain kernel Image) and bake the official aarch64 device `ksud` into `/system/bin/ksud` with a `post-fs-data` bootstrap that creates `/data/adb/ksud`, so KernelSU works from the first boot after a data wipe without the manager app (with `debug_adb=true`, `adb shell` gets root via `allow_shell=1`); `false` = no KernelSU |
| `camera_apk_url` | `MiuiCamera` APK to install. The default replaces the donor camera with a working one. Empty = keep the camera from the base/donor |
| `fit_fallback_erofs` | `true` (default) = rebuild the biggest EXT4 partitions as EROFS automatically when super does not fit. `false` = fail with a clear message |
| `debloat` | extra paths to remove, space separated. Can be left empty |
| `unlock_features` | extra `device_features` entries as `name:type:value`, space separated. Empty = script defaults, `none` = turn off |
| `disable_encryption` | leave it `true` |
| `rw_mount` | leave it `true` |
| `debug_adb` | `true` by default. ADB is on from boot (`persist.sys.usb.config=mtp,adb` in the base vendor/odm props, `ro.adb.secure=0`) and USB debugging (Security settings) is enabled (`persist.security.adbinput=1`), handy for logcat. When `include_kernelsu` is also `true`, `ksud boot-patch` runs with `--allow-shell` (`allow_shell=1` in the boot ramdisk `/ksu_config`) and the system `ksud` bootstrap creates `/data/adb/ksud` on first boot, so `adb shell` can run `su` and get root right after a data wipe without granting Shell or installing/launching the KernelSU manager. This is a debug build, so turn it off once things are stable and before sharing the zip |
| `recovery_img_url` | leave it empty |
| `release_repo` | empty = output goes to Artifacts. Set it to `owner/repo` to upload to a Release instead (needs the `RELEASE_TOKEN` secret) |

4. Wait for it to finish, then grab the zip from the **Artifacts** section of the run page. The zip is kept for 90 days. If the build fails, the working logs are uploaded as a separate artifact for 7 days.

Installed without a workflow input/option: stock Gboard (system keyboard) and the working MiuiCamera APK (replaces the donor camera, `camera_apk_url` default). Chrome is installed automatically when the donor has no browser left after debloat (`BROWSER_FALLBACK=auto`).

If the build fails, open the **Port ROM** step in the log. Every stage has a header (0/7 through 7/7), and the `[warn]` or `[fail]` lines usually point right at the problem.

### When the super partition is full

If stage 6/7 stops with *partitions exceed super capacity*, the log says how many MB are missing. In stage 6 the `LEFT` line also shows how much room is left on a successful build. To make it fit:

1. Debloat more. The log lists the 25 largest apps of the donor (stage 4), and you can add them to `debloat_packages.txt` or to the `debloat` input.
2. Lower `EXT4_HEADROOM_MB` or `EXT4_MARGIN_PCT` (see below). Every EXT4 partition carries its own free space, so this adds up over the partitions in the list.
3. Remove a partition from `ext4_partitions`. `product` is by far the biggest saving, since EXT4 is much larger than EROFS for it; that is why it is not in the default list.

### Settings you can change in the workflow

These live in the `env:` block of `.github/workflows/port-hyperos.yml` (the defaults in the scripts are the same unless noted).

| Setting | Default | What it does |
|---|---|---|
| `EXT4_HEADROOM_MB` | `32` | free space added to every EXT4 partition that is mounted rw. Small on purpose so the EXT4 partitions fit in super |
| `EXT4_MARGIN_PCT` | `104` | EXT4 image size as a percent of its content. If it is too tight the build retries by itself |
| `EXT4_RETRY_PCT` | `105` | how much bigger each retry makes the image (percent) |
| `GMS_FROM_BASE` | `auto` | `auto` copies Play Services / GSF / Play Store from the base only if the donor lacks them, `true` always fills in what is missing, `false` turns it off |
| `GMS_SCOPE` | `core` | `core` is GMS, GSF, Play Store and what they need. `all` copies every `com.google.android.*` app of the base (WebView, Chrome and keyboards excluded) |
| `BROWSER_FALLBACK` | `auto` | `auto` installs Chrome only if the donor has no browser after debloat, `true` always, `false` never |
| `CHROME_APK` | link to `com.android.chrome.apkm` | where Chrome comes from. Empty = try the base ROM. Needs a Trichrome version that matches the donor |
| `CHROME_FROM_BASE` | `true` | when `CHROME_APK` is empty, copy Chrome from the base ROM if it has one |
| `APPS_FROM_URL` | `true` | replace the Camera with the URL from the input above. `false` turns this URL install off (stock Gboard is separate and always installed) |
| `PORT_PARTITIONS` | `system system_ext product mi_ext` | partitions taken from the donor. Keep `mi_ext`: when it is missing from the list the base `mi_ext` is kept as-is, and on a cross-version port it shadows the ported product at runtime (stale priv-apps, 0-byte stubs, overlayfs mounts). The build warns when `mi_ext` is not in the list |
| `ARCH64_FIX` | `auto` | `auto` applies the 64-bit guide only when the donor is detected 64-bit-only (no `armeabi-v7a` in the abilist and/or empty `system/lib`). `true` forces it, `false` turns it off |
| `ARCH64_COPY_LIB` | `auto` | `auto` copies the base `system/lib` + `system_ext/lib` 32-bit libs only where the donor has none. `true` overwrites everything, `false` copies nothing |
| `ARCH64_RUNTIME` | `auto` | inside the 64-bit flow: `auto` overlays the base 32-bit `linker` + libs into `/system` when a 64-bit-only donor is detected (experimental), `base32` forces the overlay, `off` keeps the donor runtime untouched. The workflow input `arch64_runtime` sets this |
| `SHARED_LIB_FIX` | `auto` | `auto` adds a legacy shared-library mapping in `system_ext/etc/permissions` for Android 17 donors when a `multiArch` APK has only 64-bit libs, `true` always, `false` off. The workflow input `shared_lib_fix` sets this |
| `IORAPD` | `auto` | `persist.sys.stability.PrereadEnable`: `auto` sets it to `false` for Android 17 (API 37) donors so `iorapd` does not crash-loop, `off` sets `false` for every donor, `keep` leaves the donor value. The workflow input `iorapd` sets this |
| `MATERIAL_PROPS` | `auto` | writes the HyperOS 4 material props (`persist.sys.background_blur_*`, `persist.sys.advanced_visual_release`, `persist.sys.bionic_material_supported`) into `product/etc/build.prop`: `auto` only for Android 16+ donors with a blur-capable base, `true` always, `false` off. The workflow input `material_props` sets this |
| `EXTRA_PROPS` | `true` | a set of extra props borrowed from the CraftyOS RC1.0 reference build (issue yudharn/Porting-HyperOS-Marble#9): `true` applies only the safe subset (scheduler/affinity/minfree, perf HAL/input boost, audio HIFI/offload, haptics), `off` leaves the build unchanged, and the not-recommended/risky props are never added (privapp=log, debug.*, thermal limit, density 440, hibernate, display cwb/svi, safemedia bypass, SF timers, branding). The workflow input `extra_props` sets this |
| `AI_KEY_FIX` | `auto` | sets `input_shortcut_support_ai_key=false` in the donor `mi_ext` cust features so Settings hides the **AI button** row: `auto` for marble only, `true` always, `false` off. Environment only: GitHub caps the dispatch form at 25 inputs, so the form has no field for it |
| `CELLBROADCAST_FROM_BASE` | `auto` | copies `com.android.cellbroadcastreceiver` (and its privapp allowlist) from the base when the donor only ships the cell broadcast service: `auto`, `true`, `false`. Environment only, same 25-input cap |

The camera and stock Gboard links in the defaults point to the `Yudharmdn/boot-melt-rebase` release, while the kernel installer default is the direct `Melt-marble-v5.3-multi.zip` release asset URL (any other source can be substituted in `melt_url`). The links are checked in stage 0/7, so a dead link fails the build in seconds instead of after 20 minutes. Links must be direct HTTP(S) URLs; Google Drive or MediaFire share pages are not supported (the HTML page would be downloaded instead of the file). There is also `APPS_FORCE=true` (script only) to install an APK whose package name is not the expected one, and `CHROME_FORCE=true` to install Chrome even when the Trichrome version does not match (it will not run).

### Does it work with an Android 16 donor?

Yes. The script isn't tied to Android 17. All the checks (VINTF, VNDK, linker) adapt to whatever is in the donor ROM.

### Android 17 donors and the kernel (`epoll_pwait2`)

An Android 17 (API 37) donor's framework calls `epoll_pwait2`, which Linux only provides from 5.11 on. The marble stock kernel is 5.10.236, so RenderThread logs `Poll failed ... Function not implemented` and the boot hangs after the launcher. The Melt kernel includes the `epoll_pwait2` backport on 5.10 and provides the syscall; the default `melt_url` points to the Melt installer. Glow-Kernel v5.3 (5.10.265) is confirmed working by the issue reporter: Qualcomm's 5.10 tree backports the syscall, so a 5.10 kernel can still be enough. The version alone does not tell (5.10.236 and 5.10.265 are the same series), so the build only prints the requirement and does not block a stock kernel. With an Android 16 donor or older, the stock kernel is also fine (`melt_url` empty).

### Android 17 donors and `iorapd`

An Android 17 donor's `product/etc/build.prop` defaults to `persist.sys.stability.PrereadEnable=true`, which starts `iorapd`. `iorapd` needs `/dev/iorap_dev`; neither the stock 5.10.236 kernel nor Glow-Kernel 5.10.265/275 ships that driver, so `iorapd` exits with status 1 and init restarts it every ~5 seconds (88 lines in one boot, reported on-device). It does not block boot by itself, but it wastes CPU/battery and fills the log. With the default `iorapd=auto` the build sets the prop to `false` for Android 17 donors; older donors keep their donor value. Use `iorapd=keep` to leave the donor value untouched, or `off` to force `false` for any donor. No rc editing is needed.

### Android 17 and 64-bit-only `multiArch` shared libraries

Android 17 enforces `PackageAbiHelperImpl.maybeThrowExceptionForMultiArchCopy()` for `multiArch` shared-library APKs: an APK that has `multiArch=true` but only ships one ABI cannot be scanned on a device that natively supports both 64-bit and 32-bit ABIs. A donor such as `hongkong-ota_full-OS4.0.27.0.XFRCNXM` ships `product/app/LyraSdkSpp/LyraSdkSpp.apk` (`com.xiaomi.continuity.sdkapp`, shared library `continuity_sdk_app`) with only `lib/arm64-v8a`. The package fails the scan, so `com.android.phone`, which requires `continuity_sdk_app`, gets an empty shared-library classpath and crashes with `NoClassDefFoundError: Lcom/qti/extphone/ExtTelephonyManager`.

With the default `shared_lib_fix=auto`, API 37+ donors get a generated `system_ext/etc/permissions/hyperos-port-shared-libs.xml`:

```xml
<permissions>
    <library name="continuity_sdk_app" file="/product/app/LyraSdkSpp/LyraSdkSpp.apk" />
</permissions>
```

`SystemConfig` then registers the library against the APK directly (legacy shared-library path), even though the package itself is not installed; the phone process can load its classes. `true` applies the same mapping for older donors, `false` disables it. This was tested live by the issue reporter on the Dec-14 build: Phone stays up, both SIMs load and the IMEI is readable. The package is still not installed as a package, only available as a classpath library.

### Launcher/Recents with a base brand mismatch (POCO base, Xiaomi/Redmi donor)

The marble base is a POCO ROM, so `ro.product.brand=POCO` comes from the base vendor/odm SKU props. The donor's `system_ext/etc/init/init.miui.ext.rc` branches on that brand:

```
on init && property:ro.product.brand=POCO
    setprop ro.miui.product.home com.mi.android.globallauncher
```

A Xiaomi/Redmi donor ships `com.miui.home` (`product/priv-app/MiuiHome/MiuiHome.apk`) and no global launcher, so SystemUI/WMShell treat home as a third-party launcher:

```
ShellRecents: switch task by recents on 3p home
LauncherProxyService: proxy=null
Failed to find provider info for com.mi.android.globallauncher.launcher.settings
```

The Recents button/gesture then does not open the overview and the app-close animation is the simplified one.

`ro.*` properties are write-once, so the rc `setprop` cannot override a value an earlier build.prop already set (it fails with `Failed to set property`). That is why the reference CraftyOS port fixes this by adding `ro.miui.product.home=com.miui.home` to `product/etc/build.prop` and leaves the stock rc alone.

The build now picks the launcher that is actually installed (`scripts/apk_index.py` reads the APK manifests) and:

- writes `ro.miui.product.home=<installed launcher>` into `product/etc/build.prop` (falling back to `mi_ext`/`system_ext`/`system` build.prop if product is missing), the reference-port behaviour;
- keeps every other build.prop that already carries the key at the same value, so no stale `com.mi.android.globallauncher` survives in a partition that loads earlier;
- rewrites every `setprop ro.miui.product.home` line in the donor **and** base init rc files, so an image where no build.prop sets the key still ends up with the right launcher.

It works in both directions:

- POCO base + Xiaomi/Redmi donor (only `com.miui.home`) -> `com.miui.home`;
- Xiaomi/Redmi base + POCO donor (only `com.mi.android.globallauncher`) -> `com.mi.android.globallauncher`;
- both launchers installed -> the donor's own `ro.miui.product.home` when it points at an installed launcher, otherwise `com.miui.home`.

No workflow input is needed. If no known MIUI/HyperOS launcher is found, the rc is left untouched and the log says so, instead of guessing.

### HyperOS 4 material toggles (Advanced textures / Visual style)

HyperOS 4 Settings (`MiuiDisplaySettings`) only adds the **Advanced textures** checkbox when `persist.sys.background_blur_supported=true`, and the **Visual style** selector only when `persist.sys.bionic_material_supported=true`; miuix `HyperMaterialUtils` also reads `persist.sys.background_blur_status_default`, `persist.sys.background_blur_version` and `persist.sys.advanced_visual_release`. The donor ROM does not ship any of them, so Display & brightness has neither toggle.

The build writes all five into `product/etc/build.prop` (and keeps any other build.prop that already carries them in sync, because `persist.*` is write-once):

```
persist.sys.background_blur_supported=true
persist.sys.background_blur_status_default=true
persist.sys.background_blur_version=2
persist.sys.advanced_visual_release=4
persist.sys.bionic_material_supported=true
```

`material_props` (`auto` by default) only applies them for Android 16+ donors, and skips with a warning when the base vendor reports `ro.surface_flinger.supports_background_blur=0`, so the toggles never show up without a working blur. `true` forces them, `false` turns the block off. Because they are `persist.*` props, a clean `/data` is needed for the build.prop value to be used; on an existing install the value already stored in `/data/property` wins.

### AI button Settings entry

Settings lists an **AI button** row that is removed only when `SettingsFeatures.SUPPORT_AI_KEY_FUNCTION` is false. That flag comes from the donor `mi_ext` cust feature `input_shortcut_support_ai_key`, which is `true` there. marble (POCO F5) has no AI key, so the row opens a page for hardware that does not exist.

`hide_ai_key` (`AI_KEY_FIX=auto`) sets `input_shortcut_support_ai_key` to `false` in `mi_ext/product/etc/cust_features/device_features.xml` (only that file, the sibling cust XML files stay untouched). The other AI gates (`ai_settings`, `ai_button`) already come from the base `marble.xml` with `support_ai_task=false`. `true`/`false` force or disable it.

### Donor rear-screen payload

A donor with a second display ships `com.xiaomi.subscreencenter` (`product/app/subscreencenter`, wherever a donor puts it) plus `.../etc/pipeline_infos/com.xiaomi.subscreencenter`. marble has one display, so the app is only dead weight: a notification listener that receives every notification, a daily `RTC_WAKEUP` telemetry alarm and ~19 MB resident, while the app itself logs `skip bind: IS_INDEPENDENT_REAR_DEVICE=false`. The build drops both paths.

Settings that were already written by an earlier boot of that app (a pre-granted notification listener, `ime_support_subscreen=true`) live in `/data`, not in the image. On an existing install they can be cleared once with:

```
adb shell su -c 'cmd notification disallow_listener com.xiaomi.subscreencenter/com.xiaomi.subscreencenter.smartassistant.SmartAssistantNotificationListenerService'
adb shell su -c 'settings put secure ime_support_subscreen false'
```

### Cell broadcast receiver from the base

A donor that ships `com.android.cellbroadcastservice` but no `com.android.cellbroadcastreceiver` makes `MiuiPhoneUtils` log `IllegalArgumentException: Unknown component: ...CellBroadcastReceiver`, and emergency alerts cannot arrive. The receiver is a plain privileged app, so `cellbroadcast_from_base` (`CELLBROADCAST_FROM_BASE=auto`) copies it from the base ROM together with its privapp allowlist when the donor has none. `true` always copies, `false` turns it off. If the donor ships a *different* receiver package (for example `com.google.android.cellbroadcastreceiver`), `auto` does not add the AOSP one on top of it — two receivers for the same broadcasts mean duplicate alerts — and says so; `true` forces the copy anyway. The copy is the base app on top of a newer framework, so emergency-alert reception still needs a device test with a test alert.

### IR blaster and vibration: AIDL HAL gaps

The Android 16/17 framework asks `ServiceManager` for AIDL HAL instances, while the marble base vendor (the HyperOS 3 xiaomi.eu base, whose vendor blobs report `ro.vendor.build.version.release=12`) exposes some of them as HIDL or under a Xiaomi instance name:

| Feature | Base vendor provides | Framework waits for | Result |
|---|---|---|---|
| IR blaster | HIDL `android.hardware.ir@1.0::IConsumerIr/default` | AIDL `android.hardware.ir.IConsumerIr/default` | fixed by the included `ir-bridge` |
| Vibration | AIDL `android.hardware.vibrator.IVibrator/vibratorfeature` | AIDL `android.hardware.vibrator.IVibrator/default` | fixed by the included `vibrator-bridge` |

Both features no longer need a framework patch or an opaque binary. The build ships its own vendor AIDL services in `devices/marble/vendor/`:

- `vendor/bin/hw/vibrator-bridge` (source in `scripts/vibrator_bridge.cpp`, rebuilt with `scripts/build_vibrator_bridge.sh` using the Android NDK) registers `android.hardware.vibrator.IVibrator/default` and transparently forwards every Binder transaction, including callbacks and the AIDL version/hash queries, to the stock `android.hardware.vibrator.IVibrator/vibratorfeature` instance;
- `vendor/etc/init/vibrator-bridge.rc` starts it in the existing `hal_vibrator_default` domain;
- `vendor/etc/vintf/manifest/vibrator-bridge.xml` declares `IVibrator/default` alongside the stock `vibratorfeature` manifest;
- `scripts/vibrator_bridge_fix.py` (run by `port.sh` as `vibrator_bridge_fix`) gives the new vendor files the same `fs_config`/`file_contexts` entries as the stock vibrator HAL (`hal_vibrator_default_exec` for the binary, `vendor_configs_file` for the rc and XML), appends the minimal `hal_vibrator_default` -> `hal_vibrator_default` Binder call/fd rule to `vendor_sepolicy.cil` (the stock domain is server-only, so it may not call the vibratorfeature instance) and drops the stale precompiled policy so init compiles the updated CIL. Only that narrow rule is added; the policy is not made permissive.
- `vendor/bin/hw/ir-bridge` (source in `scripts/ir_bridge.cpp`, rebuilt with `scripts/build_ir_bridge.sh` using the Android NDK) registers `android.hardware.ir.IConsumerIr/default` and implements `transmit` / `getCarrierFreqs` by loading the stock legacy `consumerir.qcom.so` module (`open("transmitter")`, same module the stock HIDL IR service uses) and calling its `transmit` / `get_num_carrier_freqs` / `get_carrier_freqs` over `/dev/ir_spi`;
- `vendor/etc/init/ir-bridge.rc` starts it in the existing `hal_ir_default` domain (the same domain as the stock HIDL IR service);
- `vendor/etc/vintf/manifest/ir-bridge.xml` declares AIDL `android.hardware.ir` version 1 instance `IConsumerIr/default` alongside the stock HIDL IR entry;
- `scripts/ir_bridge_fix.py` (run by `port.sh` as `ir_bridge_fix`) gives the new vendor files the same `fs_config`/`file_contexts` entries as the stock IR HAL (`hal_ir_default_exec` for the binary, `vendor_configs_file` for the rc and XML) and adds them to the runtime `vendor_file_contexts`. No vendor CIL changes are needed: the stock `hal_ir_default` domain already has the init transition, `hal_ir_service` service-manager declarations, binder access to `hal_ir_client` (`system_server`) and `/dev/ir_spi` access.

`vendor_hal_note` reads the vendor/odm VINTF manifests (`scripts/vintf_hal_probe.py`) after `devices/` has been applied and for Android 16+ donors prints only what is still missing:

```
[warn] HAL: the base vendor only provides the HIDL android.hardware.ir@1.0 HAL, ... -> ConsumerIrManager.hasIrEmitter() stays false (issue #1)
```

If you supply your own bridge, drop it into `devices/marble/vendor/` (binary, rc and VINTF fragment); `apply_device_files` copies that tree over the vendor partition. The SELinux labels come from the vendor `file_contexts`, so a binary with a new name needs its own entry there (e.g. `vendor/bin/hw/vibrator-bridge u:object_r:hal_vibrator_default_exec:s0`) — otherwise the repack gives it `vendor_file` and `init` cannot start it. Reusing an existing path, such as `vendor/bin/hw/android.hardware.ir@1.0-service`, picks up the stock `hal_ir_default_exec` label automatically.

The checks to run on the phone after flashing: `service call consumer_ir 1` must return `true` for IR, `service call consumer_ir 3` must return the supported frequency ranges, and `cmd vibrator_manager synced -f oneshot 600 255` must finish (about 0.6 s) with `dumpsys vibrator_manager` showing `vibratorIds = [0]`. For vibration only the last check applies.

### AIDL perf2 / uniperf and SnapdragonServices (qnextgen)

The A17 framework waits for AIDL `vendor.qti.hardware.perf2.IPerf/default` and `vendor.xiaomi.hardware.uniperf.IUniperf/default`, while the marble base vendor only runs HIDL perf 2.3. The donor vendor also ships `qnextgen-api-fwk-mgr`, which registers `vendor.qti.snapdragonServices.ISnapdragonServices/default` and `vendor.qti.qesdhalaidl.IQesdhal/default`; perf2 blocks in `Qspmhal::registerQspm()` waiting for SnapdragonServices before it starts its binder thread pool.

Nothing proprietary is committed for this: `scripts/uniperf_perf2_fix.py` (run by `port.sh` as `uniperf_perf2_fix`) extracts the donor binaries, their recursive `DT_NEEDED` vendor library closure (plus `libapexsupport.so` from the donor system), seccomp policies, VINTF manifests, and the `MispeedDeviceConfig.json` / `MispeedMapConfig.json` / `UniperfHintMapsConfig.xml` ODM configs from the donor `vendor.img`/`odm.img` during the build, then adapts the perf2/uniperf configs to marble’s `ukee` target and rewrites the private library closure. The donor `vendor`/`odm` images are unpacked only as a source (the port keeps the base partitions) and removed afterwards.

- Donor binaries go to `/vendor/bin/hw/` (`vendor.qti.hardware.perf2-hal-service`, `vendor.xiaomi.hardware.uniperf-service`, `qnextgen-api-fwk-mgr`), private libraries to `/vendor/uniperf-perf2/lib64` and `/vendor/qnextgen/lib64` so the base HIDL perf 2.3 stack in `/vendor/lib64` stays untouched.
- `devices/marble/vendor/bin/hw/run-with-libs` (source `scripts/run_with_libs.c`, rebuilt with `scripts/build_run_with_libs.sh`) sets `LD_LIBRARY_PATH` to the private directory before `execv()`; init's `setenv`/`env` did not reach the linker for these services. The fix copies it to `run-with-libs-qesd` so init selects `vendor_hal_qesdhal_default_exec` for qnextgen and `vendor_hal_perf_default_exec` for perf2/uniperf.
- `devices/marble/vendor/etc/init/uniperf-perf2-qnextgen.rc` starts all three services and creates `/data/vendor/qesdk`; the base `qesdk-manager.rc` is replaced with a comment so the old `qesdk-manager` does not take socket `qesd`.
- Marble perf2 configs: perf2 identifies marble as target `ukee` (SM7475 `soc_id` 591), not `taro`. `uniperf_perf2_fix.py` adds `Applist="*"` ukee selection entries (drag/scroll/touch/launch/`0x1081` subtypes/`0x1083`/`0x1099`/`0x11a0`) to the base `perfboostselection.xml`, enables WLCLite in `perfconfigstore.xml`, copies the donor `commonsysnodesconfigs.xml` (`SysNode Idx="0x1C"` → `/data/vendor/lm/` needed by the WLC AppClassifier database), adapts `targetsysnodesconfigs.xml` DRM nodes to marble `/sys/class/drm/sde-crtc-0/...`, adapts the donor `<ThermalBreakConfigs>` table to marble clusters/frequencies (`cpu0`/`cpu4`/`cpu7` clamped to 1804/2496/2918 MHz), adds qcom mappings for `0x1086/1` and `0x1081/107` to `UniperfHintMapsConfig.xml`, and writes marble CPU/GPU/DDR values to `MispeedDeviceConfig.json`.
- The private `/vendor/uniperf-perf2/lib64` closure also pulls `libqti-appclassifier.so` + `libperfdb.so`/`libsqlite.so` (WLC workload classifier) and `libqti-tgpa.so`/`libqti-qape-engine.so` (scenario extension modules) from the donor vendor image. Donor `liblearningmodule.so`/`libmemperfd.so` are intentionally not added: they need the donor ABI/DB stack and crash the donor scenariod on this base (`APE_ACTION_MGR` heap corruption), and `libgamestudio_concurrency.so` is absent from the donor vendor/odm images.
- The fix adds the `fs_config`/`file_contexts` entries, runtime `vendor_file_contexts` labels (including `/data/vendor/qesdk -> vendor_data_file` and the new perf configs), `vendor_service_contexts` entries, and vendor CIL types/rules (`hal_perf2_service`, `hal_uniperf_service`, `vendor_hal_snapx_service`, `vendor_hal_qesdhalaidl_service`, all declared in the vendor policy) plus the `execute_no_trans`, binder/fd and data-dir rules; the stale precompiled policy is removed.

### HyperOSCustFeatureResolve SELinux find rules

The A17 donor framework registers the `HyperOSCustFeatureResolve` Binder service in system_server and labels it `hyperos_cust_feature_resolve_service` in `system_ext`, but `system_ext_sepolicy.cil` only grants `find` to `untrusted_app_all`. The remaining platform/vendor app domains (`mediaprovider`, `mediaprovider_app`, `network_stack`, `secure_element`, `cameramind_app`, `mosey_app`, `rkpdapp`, `vendor_qti_embmssl_app`, `vendor_wlc_app`, `vendor_qtidataservices_app`, `vendor_qcc_app`, `vendor_qti_poweroffalarm_app`, `vendor_timeservice_app`, `vendor_location_app`, `vendor_powermodule_app`, `vendor_xpanprovider_app`) get `avc: denied { find }`, `ServiceManager.getService()` returns null and `HyperOSCustFeatureResolve.get*` logs an NPE before falling back to the caller default.

`scripts/cust_feature_resolve_fix.py` (run by `port.sh` as `cust_feature_resolve_fix`) appends the narrow `service_manager find` allow rules for those domains to the ported `system_ext/etc/selinux/system_ext_sepolicy.cil` and drops stale precompiled policies so init compiles the updated CIL. Nothing is made permissive and the feature XMLs stay as shipped by the donor. Checked on device with the same rules through a KernelSU module: after reboot there are 0 `find` denials and 0 `HyperOSCustFeatureResolve` NPEs.

### Other logcat findings intentionally left alone (issue #3)

The same logcat review lists problems that a port-time script cannot fix safely. They are collected here so the next reader knows they are known, not new:

- **AIDL probes of vendor HALs** (`qspmhal.IGQspmhal`, `IMiCharge`, `misys.common.IMiSysImpl`, `IMiHwcExtension`, `ISwap`, `alarm.IAlarm`, `IVideoService`, `IFbo`): the framework keeps retrying instances the Android 12-era vendor does not register. Fixing them means porting the matching vendor HALs (or the framework fallbacks), not editing a prop; the fallbacks the donor already has (HIDL `micharge`, `misys`, `touchfeature`, `perf`) keep charging, cameras and touch working.
- **`com.miui.securitycenter` crash on `PeepProtectionPageProvider`**: the donor APK declares a provider authority twice (`...provider.bugreport`). That is a donor packaging bug inside a signed APK; fixing it needs the app source/rebuild, not the image tree.
- **netd `iptables-restore` chain errors** (`onelink_nat_chain`, `tc_limiter`, `qos_reset_OUTPUT`): the donor netd expects chains the base kernel/xtables never creates; they are cleanup failures at boot, not a broken network.
- **Missing HIDL `android.system.suspend@1.0::ISystemSuspend/default`**: the AIDL version is the one running; vendor-side stats callers just lose wakelock counters.
- **SystemUI / launcher noise** (`dock_switch_status`, missing `Trusted.ogg`, `AHardwareBuffer`/gralloc pixel formats `0x38`/`0x3b`, `Provider not found for recent tasks`): missing optional resources and pixel formats the base gralloc does not know; the launcher still works.
- **`micharge` sysfs nodes** (`fan_support`, `board_sensor_temp`, `cell1_volt`, `lpd_update_en`): those nodes do not exist on marble hardware; wired 67 W charging works through the HIDL path.
- **0-byte APK placeholders**: `apk_stub_note` now lists them (`/system/priv-app/SystemHelper/SystemHelper.apk`, `/product/app/messaging/messaging.apk` in the current donor). They are shipped empty by the donor (xiaomi.eu style stubs); the build reports them instead of inventing an APK, because PackageManager logs `Failed to parse` for each one on every boot.

### Optional extra props (borrowed from CraftyOS RC1.0)

This build can apply a set of extra props borrowed from the CraftyOS RC1.0 reference port (issue yudharn/Porting-HyperOS-Marble#9). The reference port appends a long list of props to `product/etc/build.prop` and `vendor/build.prop`, including several marked "not recommended" or carrying real trade-offs. This build keeps a **safe subset** behind a switch, `EXTRA_PROPS` (workflow input `extra_props`), which defaults to `true` (set it to `off` to disable):

```bash
EXTRA_PROPS=off ./scripts/port.sh ...    # workflow: extra_props = off
```

`EXTRA_PROPS=true` applies only:

- **scheduler / affinity / memory**: `persist.sys.miui_animator_sched.sched_threads=2`, `persist.sys.miui.sf_cores=4-7`, `ro.miui.affinity.sfui/sfre=4-6`, `ro.miui.affinity.sfuireset=0-6`, `persist.sys.minfree_def/6g/8g`, `dalvik.vm.image-dex2oat-threads=8`, `dalvik.vm.image-dex2oat-filter=speed`;
- **perf HAL / input boost**: `vendor.mm.enable.qcom_parser=16776951`, `persist.vendor.display.miui.composer_boost=4-7`, `persist.vendor.qti.input_boost_freq/ms`, `vendor.perf.gesture_fling_boost.enable=true`, `persist.vendor.cpucore.device_level=3`, `ro.vendor.qti.soc_name/model=sm7475/SM7475`;
- **audio HIFI / offload**: the `ro.vendor.audio.*` HIFI/surround/bass/virtualizer/scenario block, `ro.audio.hifi=true`, `persist.audio.hifi=true`, `persist.audio.hifi.volume=87`, the `audio.offload.*` block, `vendor.audio.offload.buffer.size.kb=64`, `aaudio.mmap_policy=2`;
- **haptics flags**: `ro.odm.mm.vibrator.audio_haptic_support=true` and `sys.haptic.media/lowPowerMode/onetrack=true`.

Deliberately **not** included, because they are "not recommended" in yudharn/Porting-HyperOS-Marble#9 or remove a limit / weaken security / change display or power behaviour:

- `ro.control_privapp_permissions=log` (relaxes the privileged-permission allowlist, a security downgrade);
- `persist.sys.enable_templimit=false` (removes the thermal limit);
- `persist.miui.density_v2=440` (changes the UI density; the port keeps marble's stock 480);
- `persist.sys.shutdown.mode=hibernate` and `ro.config.hw_quickpoweron=true` (power behaviour);
- `debug.sf.hw=1`, `debug.egl.hw=1`, `debug.hwui.use_hint_manager=true`;
- `vendor.display.enable_dpps_dynamic_fps=0`, `ro.vendor.display.cwb.supported=1`, `ro.vendor.display.svi=1`, `vendor.display.enable_default_color_mode=1`, `video.disable.ubwc=0`;
- `audio.safemedia.bypass=true` (DRM/capture policy) and the `ro.surface_flinger.set_*_timer_ms` overrides;
- the identity/branding props of the CraftyOS reference build (`ro.product.mod_device`, `ro.mi.xms.version.incremental`, `ro.miui.build.region`, ...), which describe another device rather than a tweak.

The default build is unchanged (`off`). The build log lists what was applied and reminds that the excluded props were intentionally left out.

### Google static overlays for packages the donor does not ship

Some GMS builds place `GoogleExtServicesConfigOverlay.apk` and `ModuleMetadataGoogleOverlay.apk` in `product/overlay`. They point framework resources at `com.google.android.ext.services` and `com.google.android.modulemetadata`. A donor that only carries the sminus variants (`com.android.ext.services`, `com.android.modulemetadata`) makes system_server die before zygote:

```
Required services extension package is missing
Call to getInstalledModules before metadata loaded
```

The build now drops either overlay when the package it references is not installed in the ROM (APK manifests are read with `scripts/apk_index.py`, and a matching `com.google.android.extservices*.apex` / `com.google.android.modulemetadata*.apex`, including suffixed variants such as `*_tplus_compressed.apex` or `.capex`, also counts as installed), and keeps it when the package is there (GMS donor, or copied by `gms_from_base`). Because `OverlayConfigParser` refuses to boot when `overlay/config/*.xml` lists an overlay APK that is no longer in the `overlay/` directory, the matching `<overlay package="...">` entry is removed from every `overlay/config/*.xml` (including `<merge>`d files) at the same time. The log names the reason:

```
overlay: GoogleExtServicesConfigOverlay dropped (com.google.android.ext.services is not in the ROM; its static overlay would crash system_server)
overlay config: .../product/overlay/config/config.xml: removed com.google.android.overlay.extservicesconfig (1)
```

### Warnings from a 64-bit-only donor

A donor whose `system/lib` is empty (or whose `ro.system.product.cpu.abilist` has no `armeabi-v7a`) runs the 64-bit guide in `port_arch64.sh`. Some warnings are normal there and do not fail the build:

- `arch64: ... fs_config/file_contexts: N paths not in the base config` — the base ROM's labels could not be matched. After the fix in this repo the labels are copied; if it still shows `0 copied`, the base config for that partition is missing and the toolkit falls back to guessing labels.
- `arch64: com.android.runtime.apex has NO bin/linker` — the donor runtime has no 32-bit linker, so the base `/system/bin/linker` symlink dangles and 32-bit vendor binaries (some camera/audio HALs) may fail to start. This is a limitation of the donor. With the default `arch64_runtime=auto` the build auto-detects a 64-bit-only donor and overlays the base 32-bit linker + libs into `/system` (experimental, keeps the donor 64-bit runtime untouched, not tested on a device); set `arch64_runtime=off` to keep the donor runtime exactly as-is, or try a donor that still ships 32-bit libs (64-32).
- `arch64: this guide was tested by others on other devices (T2PAS)` — an informational note; if it bootloops, try `ARCH64_COPY_LIB=true`/`false`.
- `linker: ... MISSING libc.so/libdl.so/libm.so/...` — the linker check that runs **before** the 64-bit patch reports the missing 32-bit runtime libs. With the default `arch64_runtime=auto` the patch overlays the base linker + libs and the re-check right after it reports `32-bit: all dependencies found`; the pre-patch warning can still remain in the log and in the GitHub annotations. With `arch64_runtime=off` the 32-bit libraries stay missing and vendor 32-bit binaries may fail to start.
- `super does not fit: ... rebuilt as EROFS` — the extra partition you put in `ext4_partitions` does not fit in `super`; `fit_fallback_erofs` keeps it read-only instead of failing the build. Remove that partition from `ext4_partitions` to avoid it.
- `mi_ext is not in PORT_PARTITIONS` — the donor's `mi_ext` is not used, so the base one stays. On a cross-version port that leaves an old `mi_ext` (stale apps, overlayfs mounts) shadowing the ported product; add `mi_ext` back to `PORT_PARTITIONS` unless the donor has no `mi_ext`.

The build can succeed (zip created, integrity OK) while these warnings remain; they describe donor compatibility, not a failure of the porting script.

### SELinux labels and owners

The repackers take uid/gid/mode from `fs_config` and the SELinux label from `file_contexts`. `extract.erofs` builds disagree on the key format: the toolkit's extractor writes `system/bin/init`, while the 2.0.0 build from erofs-utils 1.9.4 writes `/bin/init` (mount point stripped). With the second form every lookup in `fspatch.py`/`contextpatch.py` missed, so both `e2fsdroid` and `mkfs.erofs` fell back to `root:root` and `u:object_r:system_file` for **every** file. The images packed and flashed fine and could not boot with SELinux enforcing (issue yudharn/Porting-HyperOS-Marble#2).

The build now normalizes the keys right after extraction, verifies `fs_config`/`file_contexts` against the extracted tree, and aborts before repacking if either one is empty or lost the labels. The log shows the result per partition:

```
configfix: system: fs_config 3976/3976, file_contexts 3976/3976 entries matched
```

A following `configs look sane (...)` line reports how many files and distinct SELinux labels it found.

The **image root** needs its own label. `e2fsdroid` and `mkfs.erofs` do not look up `/`, they look up the mount point (`/system`), so the label of the root inode is taken from `/system` in `file_contexts`. The old build wrote the extractor's `/` entry only, `contextpatch` then added `/system u:object_r:system_file` and the image root became `system_file`. marble mounts the system image at `/` (system-as-root), so zygote's `mount("/", MS_SLAVE)` was denied (`avc: denied { mounton } path="/" ... tcontext=u:object_r:system_file:s0`) and the phone never left the boot animation. The build now writes the root label to `/`, `/<partition>` and `/<partition>/`, and for `system` it is forced to `u:object_r:rootfs:s0`. The log line ends with the label that will land on the root inode:

```
configfix: system: configs look sane (3976 files, 41 labels, root u:object_r:rootfs:s0)
```

If the root label is wrong, `verify` fails with `image root (/system) is labeled ... not u:object_r:rootfs:s0`.

If you see `matched less than half of the paths` or `fs_config is empty`, the build stops on purpose: the resulting image would not boot. The check runs on every partition that gets rebuilt, including `vendor`/`odm` from the base.

## Flashing

1. Before flashing, check the SHA-256 of the downloaded zip against the `.sha256` published next to it:

   ```sh
   sha256sum -c HyperOS_..._port_....zip.sha256      # Linux/macOS
   certutil -hashfile HyperOS_..._port_....zip SHA256 # Windows
   ```

   If the hash does not match, download the zip again. A damaged zip can stop halfway through writing `super`; the installer now aborts with a clear error instead of reporting success, but the partition may already be partially written.

2. Boot into OrangeFox.
3. Install the zip.
4. **Format Data** (Wipe → Format Data → type `yes`). This is required on a first install, because encryption is disabled and the Android version is different. Skip it and you will almost certainly bootloop.
5. Reboot to System. The first boot takes a while, up to 10 minutes, so be patient.

Updating later to a newer build made with the same settings usually doesn't need another format.

The build also runs `unzip -t` on the finished zip, so a zip damaged during packaging fails the build instead of being published.

## After installing, keep in mind

Some apps are removed through `debloat_packages.txt`, so a few things are on you:

- **Browser:** Xiaomi's browser is on the debloat list, so Chrome is added from `CHROME_APK` when the donor has no browser. If the build log says Chrome was skipped (Trichrome version mismatch, or no source), there is no browser at all, so have a browser APK ready.
- **Camera:** the camera is replaced by default from `camera_apk_url`. Whether that version runs well on marble is only known after flashing. Set the input to `""` to keep the donor's (or the base's) camera instead.
- **Google apps:** whatever the donor ships stays. xiaomi.eu donors come with Play Store and Play Services, official Chinese OTAs usually don't. The build log lists them under `Google:`.
- **NFC:** not removed. Nothing in `debloat_packages.txt` touches it. If you want it gone, add the NFC app to that list.
- **Other things that are gone:** Print, SIM Toolkit, the QR Scanner, Find Device, Joyose (game profiles), the Downloads app UI (the download provider stays), Notes, Music, Sound Recorder, Compass, Health and Mi Share. `debloat_packages.txt` is the full list, and the build log shows what was actually removed.

## Tweaking the debloat list

Everything lives in `debloat_packages.txt`, and the format is relaxed:

```
com.miui.notes                 # remove by package name
MiuiCompass                    # or by APK folder name
product/app/SogouIME           # or by full path
!product/priv-app/MiuiCamera   # a leading ! means never remove this
```

A couple of rules:

- **Missing packages:** anything that isn't in the ROM is just skipped, and the build doesn't fail.
- **Important apps:** SystemUI, Settings, the launcher, Security, GMS, WebView and similar are protected by the script, so even if one ends up on the list by accident it won't be removed.

## marble-specific files

The `devices/marble/` folder holds files that get copied over the ROM before it's packed, so it keeps matching the marble hardware:

```
devices/marble/product/etc/device_features/   marble.xml, marblein.xml
devices/marble/product/etc/displayconfig/     display & brightness config
devices/marble/product/overlay/               DevicesOverlay.apk, DevicesAndroidOverlay.apk,
                                              AospFrameworkResOverlay.apk, MiuiFrameworkResOverlay.apk
devices/marble/vendor/bin/hw/vibrator-bridge  AIDL IVibrator/default bridge (source: scripts/vibrator_bridge.cpp)
devices/marble/vendor/etc/init/vibrator-bridge.rc
devices/marble/vendor/etc/vintf/manifest/vibrator-bridge.xml
devices/marble/vendor/bin/hw/ir-bridge        AIDL IConsumerIr/default service over consumerir.qcom.so (source: scripts/ir_bridge.cpp)
devices/marble/vendor/etc/init/ir-bridge.rc
devices/marble/vendor/etc/vintf/manifest/ir-bridge.xml
devices/marble/vendor/bin/hw/run-with-libs     LD_LIBRARY_PATH launcher for donor perf2/uniperf/qnextgen (source: scripts/run_with_libs.c)
devices/marble/vendor/etc/init/uniperf-perf2-qnextgen.rc
```

These are copied after the files taken straight from the base ROM, so when the same file exists in both places, the one in this folder wins. If there's anything else you want forced to the marble version, just drop it in here using the same folder structure as in the ROM.

## If it bootloops

With `debug_adb` on, adb starts early in boot, so in most cases you can pull logs even while the phone is stuck on the boot animation:

```
adb wait-for-device logcat -b all > boot.log
adb shell dmesg > dmesg.log
```

Things worth searching for:

```
grep -iE "FATAL|vintf|avc: denied|init: .*failed|hidl|aidl" boot.log
```

If the phone keeps rebooting by itself, boot into OrangeFox and look in `/sys/fs/pstore/`. If the kernel has pstore enabled, the log from the previous boot ends up there.

A few signatures from a HyperOS 3 / Android 17 donor, and what they mean:

- `apexd: Native process 'iorapd' is crashing` repeated every ~5 s: the donor's `iorapd` needs `/dev/iorap_dev`, which the marble 5.10 kernel does not provide. It does not block boot, but it crash-loops and spams the log. The build sets `persist.sys.stability.PrereadEnable=false` for Android 17 donors by default (`iorapd=auto`); with an older build or `iorapd=keep`, set it to `false` (or use `iorapd=off`), or remove `system_ext/etc/init/init.launch_boost.rc` (and the `iorapd` binary) from the port.
- `com.android.phone` crash-loops with `NoClassDefFoundError: Lcom/qti/extphone/ExtTelephonyManager` while Settings loads the same class: a donor `multiArch` shared-library APK with only 64-bit libs was rejected by the Android 17 ABI check, so Phone lost all shared libraries. The build now adds the legacy mapping automatically (`shared_lib_fix=auto`, see **Android 17 and 64-bit-only `multiArch` shared libraries** above).
- `Poll failed ... Function not implemented` from RenderThread, or a boot that reaches the launcher and then freezes: the framework needs `epoll_pwait2`. Use the custom kernel from **Android 17 donors and the kernel (`epoll_pwait2`)** above.
- Recents/overview does not open while the log shows `ShellRecents: switch task by recents on 3p home`, `LauncherProxyService: proxy=null` or `Failed to find provider info for com.mi.android.globallauncher.launcher.settings`: the donor `init.miui.ext.rc` set `ro.miui.product.home` from the POCO base brand to a launcher the donor image does not contain. The build now rewrites it to the installed launcher (see **Launcher/Recents with a base brand mismatch** above); on an older build, `resetprop ro.miui.product.home com.miui.home` followed by `kill -9 $(pidof system_server)` (a SystemUI restart alone is not enough).
- `Required services extension package is missing` or `Call to getInstalledModules before metadata loaded`: a Google static overlay points at a GMS package the donor does not ship. The build now removes those overlays automatically (see **Google static overlays** above); if you are running an older build, remove `product/overlay/GoogleExtServicesConfigOverlay.apk` and `product/overlay/ModuleMetadataGoogleOverlay.apk` **and their `<overlay package="...">` lines in `product/overlay/config/*.xml`** (a dangling entry there stops `OverlayConfigParser` before zygote).
- `avc: denied { mounton } path="/" ... tcontext=u:object_r:system_file:s0`: the system image root inode is labeled `system_file` instead of `rootfs`. Fixed by the root-label handling in **SELinux labels and owners**; with an older build, `adb shell chcon u:object_r:rootfs:s0 /` (or fix the image's `file_contexts` and reflash) is only a temporary workaround, because the label comes back on the next build.

## Repo layout

```
.github/workflows/port-hyperos.yml   the main workflow (build)
.github/workflows/validate.yml       fast checks on push (bash -n, shellcheck, pyflakes)
scripts/port.sh                      the whole porting process lives here
scripts/configfix.py                 normalizes fs_config/file_contexts keys and verifies the image root label
scripts/overlay_config_clean.py      removes a dropped overlay from overlay/config/*.xml
scripts/lp_tool.py                   reads super & payload.bin metadata
scripts/fstab_patch.py               patches fstab
scripts/prop_merge.py                merges marble props into the port
scripts/prop_effective.py            shows which props actually apply at boot (init load order)
scripts/port_extras.sh               AOD overlay, overlay value merge, static RRO re-signing, MIUI idmap policy, Provision PAI overlay, A17 rounded-corner overlay, Millet, device_features unlock, material props, AI key, rear screen, cell broadcast, files from base
scripts/provision_pai_overlay.py     builds the ProvisionPaiFix static RRO from the donor Provision.apk raw wizard scripts
scripts/round_corner_overlay.py      adds the A17 SystemUI rounded-corner bools to the decoded DevicesOverlay.apk
scripts/port_arch64.sh               64-bit-only donor fixes on top of the 64-32 marble vendor (ARCH64_FIX) + experimental 32-bit runtime overlay (ARCH64_RUNTIME)
scripts/port_gms.sh                  copies Play Services / GSF / Play Store from the base when the donor has none
scripts/port_chrome.sh               installs Chrome when the donor has no browser (checks the Trichrome version)
scripts/port_apps.sh                 replaces Camera from a link (enabled by default)
scripts/kernel_installer.sh          Melt-like AnyKernel3 installer: Image, KernelSU LKM via ksud boot-patch, vendor_boot/vendor_dlkm modules, ksud bootstrap
scripts/kernel_modules_config.py     adds fs_config/file_contexts entries for the Melt modules in vendor_dlkm
scripts/ksu_bootstrap.sh             post-fs-data bootstrap: copy /system/bin/ksud to /data/adb/ksud with ksu_file label
scripts/ksu_bootstrap_config.py      adds fs_config/file_contexts entries for the KernelSU ksud bootstrap files
scripts/device_features_unlock.py    turns on/sets features in device_features/*.xml (also single-file mode for mi_ext cust features)
scripts/vintf_hal_probe.py           lists the HAL instances a vendor VINTF manifest declares (AIDL/HIDL)
scripts/vibrator_bridge.cpp          own vendor AIDL bridge for IVibrator/default -> IVibrator/vibratorfeature
scripts/build_vibrator_bridge.sh     builds devices/marble/vendor/bin/hw/vibrator-bridge with the Android NDK
scripts/vibrator_bridge_fix.py       labels the bridge files and adds the minimal vendor CIL rule (issue #2)
scripts/ir_bridge.cpp                own vendor AIDL IConsumerIr/default service over the stock consumerir.qcom.so module
scripts/build_ir_bridge.sh           builds devices/marble/vendor/bin/hw/ir-bridge with the Android NDK
scripts/ir_bridge_fix.py             labels the IR bridge files and updates runtime vendor_file_contexts (issue #1)
scripts/run_with_libs.c              tiny LD_LIBRARY_PATH launcher for the donor perf2/uniperf/qnextgen services
scripts/build_run_with_libs.sh       builds devices/marble/vendor/bin/hw/run-with-libs with the Android NDK
scripts/uniperf_perf2_fix.py         extracts donor perf2/uniperf/qnextgen binaries/libs/configs, labels them and adds vendor CIL rules
tests/test_uniperf_perf2_fix.sh      regression test for the donor perf2/uniperf/qnextgen extraction labels/policy
tests/test_arch64_sync.sh            regression test for the arch64 base/port config path matching
tests/test_arch64_runtime.sh         regression test for the 32-bit runtime overlay (linker + libs as real files)
tests/test_arch64_autodetect.sh      regression test for the 64-bit-only donor detection and ARCH64_RUNTIME=auto decision
tests/test_arch64_vold.sh            regression test for keeping newer-donor vold/vold_prepare_subdirs (issue #5)
tests/test_configfix.sh              regression test for fs_config/file_contexts keys and the image root label
tests/test_google_overlays.sh        regression test for dropping broken Google static overlays + their config entries
tests/test_overlay_sign.sh           regression test for re-signing v1-only/unsigned static overlays (issue #5)
tests/test_miui_idmap.sh             regression test for libmiui_runtime idmap policy patch + forced MIUI overlay re-signing
tests/test_autoinstall.sh             regression test for removing Play Auto Install (android.autoinstalls.config.*) stubs/configs
tests/test_provision_pai_overlay.sh   regression test for the com.android.provision PAI/VPA static RRO (com.magicporter.paifix)
tests/test_round_corner_overlay.sh    regression test for the A17 rounded-corner flags in DevicesOverlay.apk
tests/test_iorapd.sh                  regression test for gating persist.sys.stability.PrereadEnable (iorapd)
tests/test_shared_lib_fix.sh          regression test for the multiArch 64-bit-only shared-library fallback
tests/test_launcher_home.sh           regression test for ro.miui.product.home vs the installed launcher (Recents)
tests/test_material_props.sh          regression test for the HyperOS 4 material props (Advanced textures / Visual style)
tests/test_ai_key.sh                  regression test for hiding the AI button cust feature
tests/test_rear_screen.sh             regression test for dropping the donor rear-screen payload
tests/test_cellbroadcast.sh           regression test for copying the cell broadcast receiver from the base
tests/test_vendor_hal_note.sh         regression test for the AIDL-vs-HIDL warnings (IR, vibrator)
tests/test_vibrator_bridge.sh         regression test for the vibrator bridge files, labels, CIL rule and stale policy removal
tests/test_ir_bridge.sh               regression test for the IR bridge files, labels and runtime file_contexts (issue #1)
tests/test_ksu_allow_shell.sh         regression test for ksud boot-patch --allow-shell with debug_adb (issue #4)
tests/test_ksu_bootstrap.sh           regression test for the system ksud bootstrap files, init.rc import and config entries (issue #4)
tests/test_default_apps.sh            regression test for stock Gboard / camera defaults and removal of bundled modified apps
scripts/vintf_check.py               checks VINTF, vendor vs framework
scripts/linker_check.py              checks the libraries vendor needs
scripts/installer_sanitize.py        makes sure the installer never wipes data
scripts/sparse_split.py              splits super into super.img.0..N (only with SUPER_SINGLE=false)
scripts/apk_index.py                 reads package names from APKs
scripts/apk_static_lib.py            reads static shared library info (Trichrome) from an APK
scripts/apk_shared_libs.py           finds 64-bit-only multiArch shared-library APKs (A17 fallback)
scripts/apk_bundle.py                unpacks an .apkm/.apks/.xapk bundle (base + splits)
scripts/apk_perms.py                 lists the permissions an APK asks for (builds the privapp allowlist)
scripts/update-binary.in             fallback installer (when not using the base META-INF)
debloat_packages.txt                 the debloat list
devices/marble/                      marble-specific files
```

## Credits

- [yudharn/Porting-HyperOS-Marble](https://github.com/yudharn/Porting-HyperOS-Marble), the upstream project this repository started as a fork of — an excellent starting point
- [toraidl/hyperos_port](https://github.com/toraidl/hyperos_port) and [toraidl/HyperOS-Port-Python](https://github.com/toraidl/HyperOS-Port-Python), the porting toolkit and references used here
- [sekaiacg/erofs-utils](https://github.com/sekaiacg/erofs-utils) for extract.erofs
- xiaomi.eu for the marble base ROM
- [Pzqqt/android_kernel_xiaomi_marble] for Melt kernel
- [tiann/kernelSU] for KernelSU LKM

---

Use at your own risk. If your phone bootloops, don't panic: you can always go back through OrangeFox or the official fastboot ROM.
