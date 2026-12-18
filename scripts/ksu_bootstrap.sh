#!/system/bin/sh
# Bootstrap KernelSU userspace daemon after a data wipe (issue #4).
#
# Runs from ksu-bootstrap.rc (on post-fs-data) as u:r:ksu:s0, before the
# post-fs-data command KernelSU appends to /system/etc/init/hw/init.rc.
# KernelSU su-compat redirects /system/bin/su to /data/adb/ksud only when that
# file exists; the manager app normally creates it on its first launch. Copy
# the official ksud baked into /system/bin here so `su` works from the first
# boot with allow_shell=1, without installing/launching the manager.
set -u

src=/system/bin/ksud
dst=/data/adb/ksud
tmp="${dst}.tmp"

[ -x "$src" ] || exit 0

if [ ! -x "$dst" ]; then
    mkdir -p /data/adb || exit 1
    rm -f "$tmp"
    cp -f "$src" "$tmp" || exit 1
    chown 0:0 "$tmp" || exit 1
    chmod 0755 "$tmp" || exit 1
    if ! chcon u:object_r:ksu_file:s0 "$tmp"; then
        rm -f "$tmp"
        exit 1
    fi
    mv -f "$tmp" "$dst" || exit 1
fi

# keep the daemon executable and labeled even if an older copy was left behind
chown 0:0 "$dst" || exit 1
chmod 0755 "$dst" || exit 1
chcon u:object_r:ksu_file:s0 "$dst" || exit 1
exit 0
