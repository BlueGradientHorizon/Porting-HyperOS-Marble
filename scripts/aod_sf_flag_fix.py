#!/usr/bin/env python3
"""Deliver MI_LAYER_AOD from the A17 SurfaceFlinger to the base A15 HWC/kernel.

The A17 donor libmisurfaceflinger.so sets the MI_LAYER_AOD bit in the z-order
high byte (0x04000000) only for layers of type 0x13, and that type is assigned
by registerLayerType() only to a layer named "AOD".  HyperOS 4 SystemUI no
longer creates such a layer: classic AOD is drawn in existing layers whose
types are 0x26 (Wallpaper BBQ wrapper), 0x2f (VRI-StatusBar) and 0x10
(VRI-NotificationShade).  As a result updateMiFodFlag() never sets bit 2 of the
high byte, HWCDisplay/SDM forward 0x10 instead of 0x14 to mi_fod_sync_info and
the base A15 msm_drm.ko keeps treating every commit as AOD exit (early NOLP on
wake).

Patch MiSurfaceFlingerImpl::updateMiFodFlag(): in the per-output-layer loop
replace the unconditional ldr/orr/str of the 0x10000000 high byte with a branch
to a small code cave that also sets/clears 0x04000000 according to the
"AOD hasAOD" state byte [this+0x5a2] (updated by checkLayerStack()).  The cave
lives in the executable LOAD segment padding after .text; the segment's
p_filesz/p_memsz are extended to cover it.

Tested against the A17 global donor libmisurfaceflinger.so
SHA-256 6282c9e8c22250e14846dd451a4efb8e4b2224fe7997fccac344afb45cd5c976
(patched: cbcbf6ea54d726e8bea3e616b90f7b8590b1c6b96ad06b753635ae91ae19c349).

Usage: aod_sf_flag_fix.py <port_fs_root>
"""
import os
import struct
import sys

CANDIDATES = (
    "system_ext/lib64/libmisurfaceflinger.so",
    "system/lib64/libmisurfaceflinger.so",
)

CALL_OFF = 0x58528
CAVE_OFF = 0x9B640
CAVE_END = 0x9B680

# ldrb w8,[x20,#0x920] ; mov x23,x0 ; tbnz w8,#0,0x58534
GUARD_ORIG = bytes.fromhex("88826439f70300aa88000037")
# ldr w8,[x23,#8] ; orr w8,w8,#0x10000000 ; str w8,[x23,#8]
CALL_ORIG = bytes.fromhex("e80a40b908010432e80a00b9")
CALL_PATCHED = bytes.fromhex("460c01141f2003d51f2003d5")
# cave at 0x9b640:
#   ldr  w8,[x23,#8]
#   orr  w8,w8,#0x10000000
#   orr  w9,w8,#0x04000000
#   and  w10,w8,#0xfbffffff
#   ldrb w11,[x20,#0x5a2]
#   cmp  w11,#0
#   csel w8,w9,w10,ne
#   str  w8,[x23,#8]
#   b    0x58534
CAVE_CODE = bytes.fromhex(
    "e80a40b908010432090106320a7905128b8a56397f01007128118a1ae80a00b9"
    "b5f3fe17"
)
SEG_OFF = 0x40000
SEG_SIZE_ORIG = 0x5B638
SEG_SIZE_PATCHED = 0x5B680


def find_file(root):
    for rel in CANDIDATES:
        path = os.path.join(root, rel)
        if os.path.isfile(path):
            return rel, path
    return None, None


def patch_file(path):
    with open(path, "rb") as f:
        data = bytearray(f.read())

    if (data[CALL_OFF:CALL_OFF + len(CALL_PATCHED)] == CALL_PATCHED
            and data[CAVE_OFF:CAVE_OFF + len(CAVE_CODE)] == CAVE_CODE):
        return "already prepared"

    if len(data) < CAVE_END:
        raise SystemExit("aod-sf-flag-fix: unexpected libmisurfaceflinger.so size "
                         "(too small for the code cave)")
    if data[CALL_OFF:CALL_OFF + len(CALL_ORIG)] != CALL_ORIG:
        raise SystemExit("aod-sf-flag-fix: unexpected libmisurfaceflinger.so layout "
                         "(updateMiFodFlag z-order store not found)")
    if data[CALL_OFF - len(GUARD_ORIG):CALL_OFF] != GUARD_ORIG:
        raise SystemExit("aod-sf-flag-fix: unexpected libmisurfaceflinger.so layout "
                         "(updateMiFodFlag guard not found)")
    if any(data[CAVE_OFF:CAVE_END]):
        raise SystemExit("aod-sf-flag-fix: unexpected libmisurfaceflinger.so layout "
                         "(executable cave area is not empty)")

    e_phoff = struct.unpack_from("<Q", data, 0x20)[0]
    e_phentsize = struct.unpack_from("<H", data, 0x36)[0]
    e_phnum = struct.unpack_from("<H", data, 0x38)[0]
    if e_phentsize != 56:
        raise SystemExit("aod-sf-flag-fix: unexpected ELF program header size")
    exec_ph = None
    for idx in range(e_phnum):
        off = e_phoff + idx * e_phentsize
        p_type, p_flags, p_offset, p_vaddr, _paddr, p_filesz, p_memsz, p_align = \
            struct.unpack_from("<IIQQQQQQ", data, off)
        if p_type == 1 and (p_flags & 1) and p_offset <= CALL_OFF < p_offset + p_filesz:
            exec_ph = (off, p_offset, p_vaddr, p_filesz, p_memsz, p_align)
            break
    if exec_ph is None:
        raise SystemExit("aod-sf-flag-fix: executable LOAD segment not found")
    ph_off, p_offset, p_vaddr, p_filesz, p_memsz, p_align = exec_ph
    if (p_offset != SEG_OFF or p_vaddr != SEG_OFF or p_align != 0x4000
            or p_filesz != SEG_SIZE_ORIG or p_memsz != SEG_SIZE_ORIG):
        raise SystemExit("aod-sf-flag-fix: unexpected libmisurfaceflinger.so ELF "
                         "executable LOAD segment layout")

    data[CALL_OFF:CALL_OFF + len(CALL_PATCHED)] = CALL_PATCHED
    data[CAVE_OFF:CAVE_OFF + len(CAVE_CODE)] = CAVE_CODE
    struct.pack_into("<QQ", data, ph_off + 32, SEG_SIZE_PATCHED, SEG_SIZE_PATCHED)
    with open(path, "wb") as f:
        f.write(data)
    return "patched"


def patch(root):
    rel, path = find_file(root)
    if rel is None or path is None:
        print("aod-sf-flag-fix: system_ext/lib64/libmisurfaceflinger.so missing, skipped")
        return []
    status = patch_file(path)
    if status == "already prepared":
        print("aod-sf-flag-fix: system_ext tree already prepared")
        return []
    return [rel + " updateMiFodFlag: deliver MI_LAYER_AOD (0x04000000) for all AOD output layers"]


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    changed = patch(argv[1])
    for line in changed:
        print("aod-sf-flag-fix: " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
