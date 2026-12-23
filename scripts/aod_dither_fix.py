#!/usr/bin/env python3
"""Stop the IGC dither histogram refresh loop in Doze/AOD.

The base (marble) vendor displayfeature HAL (libdither.so) keeps the
Dither::threadFuncIGCDitherHist worker running in Doze: Dither::setDisplayState()
stops the histogram only for state 0 (screen off), but Doze is state 2.  Every
~500 ms the worker calls histogram_operation(2) -> DisplayEffectBase::
setDisplayEffect(6) -> composer DPPS prop -> HWCCallbacks::Refresh -> SF
onRefresh -> full composition loop (~543 ms) while the screen is in AOD.

Patch the state check in Dither::setDisplayState() from CBZ (state == 0) to TBZ
on bit 0 (state even): state 0 (off) and 2 (Doze) stop the histogram, state 1
(ON) keeps it running.  The histogram restarts normally when the screen wakes.

Usage: aod_dither_fix.py <base_fs_root>
"""
import os
import sys

# ldr w8, [x19, #192] ; cbz w8, +0x18  ->  ldr w8, [x19, #192] ; tbz w8, #0, +0x18
ORIG = bytes.fromhex("68c240b9c8000034")
PATCHED = bytes.fromhex("68c240b9c8000036")


def patch(root):
    path = os.path.join(root, "vendor", "lib64", "libdither.so")
    if not os.path.isfile(path):
        print("aod-dither-fix: vendor/lib64/libdither.so missing, skipped")
        return []
    with open(path, "rb") as f:
        data = f.read()
    if data.count(PATCHED) == 1:
        print("aod-dither-fix: vendor tree already prepared")
        return []
    if data.count(ORIG) != 1:
        raise SystemExit("aod-dither-fix: unexpected libdither.so layout "
                         "(Dither::setDisplayState pattern not found uniquely)")
    data = data.replace(ORIG, PATCHED, 1)
    with open(path, "wb") as f:
        f.write(data)
    changed = ["vendor/lib64/libdither.so Dither::setDisplayState: stop IGC dither histogram in Doze"]
    return changed


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    changed = patch(argv[1])
    for line in changed:
        print("aod-dither-fix: " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
