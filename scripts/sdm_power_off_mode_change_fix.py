#!/usr/bin/env python3
"""Reject HWC mode changes while the display is not ON.

The base (marble) vendor composer service HWCDisplay::SetActiveConfigWithConstraints()
only calls into SDM core when current_power_mode_ == ON.  For Off/Doze/DozeSuspend
it just logs the request and returns HWC::Error::NONE (0) without applying or
remembering the configuration.

Android 17 SurfaceFlinger trusts the success, finalizes the requested mode as
active and keeps the 120 Hz desired mode.  If the panel was at 60 Hz before
screen off/AOD, the base SDM stays on config 0 and restores 60 Hz on wake while
SF believes it is already at 120 Hz.  The wake callback then requests 120 Hz
again, SF sees active == desired and sends no mode change, and the panel stays
at 60 Hz (visually all animations run at half speed) until some later scroll /
animation makes SF switch to 60 Hz and back to 120 Hz.

Make the non-ON path return an error (HWC::Error::BAD_CONFIG, w19 = 1) instead
of success.  SF's initiateDisplayModeChanges() then drops the desired mode
request (ModeChangeResult::Aborted); the mode remains the old 60 Hz and the
normal display-state callback / policy evaluation after power ON re-applies
120 Hz on the powered display.  The original power-mode debug log line on this
non-ON path is skipped; ON path is unchanged.

Patch in HWCDisplay::SetActiveConfigWithConstraints (file offset 0x774fc):
  ldr  w8,[x21,#0x124]     ; current_power_mode_
  cmp  w8,#3               ; if > 3 or
  b.hi 0x7753c             ;   == 2 (ON) -> validate/apply
  cmp  w8,#2
  b.eq 0x7753c
->
  ldr  w8,[x21,#0x124]
  cmp  w8,#2
  b.ne 0x775ac             ; -> mov w19,#1; return error
  b    0x7753c
  nop

Tested against the base marble composer-service
SHA-256 8bbc1fe7c01b2ac57e72864b195072baca5c70c672b0a36311c8a5b9b48cebf7
(patched: 0ac1788cb445724d9f089efdef3bddcb1f739b06b96b9bdae24b7a57e4d75691).

Usage: sdm_power_off_mode_change_fix.py <base_fs_root>
"""
import os
import sys

REL = os.path.join("vendor", "bin", "hw",
                   "vendor.qti.hardware.display.composer-service")

# ldr w8,[x21,#0x124] ; cmp w8,#3 ; b.hi 0x7753c ; cmp w8,#2 ; b.eq 0x7753c
ORIG = bytes.fromhex("a82641b91f0d0071c80100541f09007180010054")
# ldr w8,[x21,#0x124] ; cmp w8,#2 ; b.ne 0x775ac ; b 0x7753c ; nop
PATCHED = bytes.fromhex("a82641b91f090071410500540d0000141f2003d5")


def patch(root):
    path = os.path.join(root, REL)
    if not os.path.isfile(path):
        print("sdm-power-off-mode-change-fix: vendor composer-service missing, skipped")
        return []
    with open(path, "rb") as f:
        data = f.read()
    if data.count(PATCHED) == 1:
        print("sdm-power-off-mode-change-fix: vendor tree already prepared")
        return []
    if data.count(ORIG) != 1:
        raise SystemExit("sdm-power-off-mode-change-fix: unexpected composer-service "
                         "layout (SetActiveConfigWithConstraints power-mode check "
                         "not found uniquely)")
    data = data.replace(ORIG, PATCHED, 1)
    with open(path, "wb") as f:
        f.write(data)
    return ["vendor/bin/hw/vendor.qti.hardware.display.composer-service "
            "SetActiveConfigWithConstraints: reject mode changes while display is not ON"]


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    for line in patch(argv[1]):
        print("sdm-power-off-mode-change-fix: " + line)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
