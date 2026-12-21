#!/usr/bin/env python3
"""
round_corner_overlay.py - add the A17 SystemUI rounded-corner enable flags to a
decoded devices overlay APK directory (apktool d output).

Android 17 MiuiSystemUI gates ScreenDecorations' rounded-corner mask windows
(RoundCornerTop / RoundCornerBottom, the marble screen_round_corner_* PNGs and
new_round_height_* dimens that come from the base A15 DevicesOverlay.apk) on:

  bool/support_prop_round_corner  (dynamic sys.display.rounded_corner_type path)
  bool/support_round_corner       (static enable path)

Both default to false in the donor SystemUI APK; the donor's own (A17)
DevicesOverlay sets them, but the port replaces that overlay with the marble A15
one, which only knows the obsolete bool/new_round_corner_size. Without the flags
ScreenDecorations never creates the corner overlays, so the launcher open
animation's 90 px window corners reveal the wallpaper / physical corner across
the larger smooth screen mask as flashing dark corners.

Usage: round_corner_overlay.py <decoded-dir>
Prints: changed=<0|1> added_bools=<N> updated_bools=<N> added_public=<N>
"""
import os
import sys
import xml.etree.ElementTree as ET

TARGET_BOOLS = (
    ("support_round_corner", "true"),
    ("support_prop_round_corner", "false"),
)


def load_root(path):
    if os.path.isfile(path):
        root = ET.parse(path).getroot()
        if root is None:
            raise ValueError("empty XML root in %s" % path)
        return root
    return ET.Element("resources")


def write_tree(root, path):
    tree = ET.ElementTree(root)
    ET.indent(tree, space="    ")
    data = ET.tostring(root, encoding="unicode")
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write('<?xml version="1.0" encoding="utf-8"?>\n')
        fh.write(data)
        fh.write("\n")


def main():
    if len(sys.argv) != 2:
        print("usage: round_corner_overlay.py <decoded-dir>", file=sys.stderr)
        return 2
    dec = sys.argv[1]
    values = os.path.join(dec, "res", "values")
    os.makedirs(values, exist_ok=True)

    bools_path = os.path.join(values, "bools.xml")
    bools_root = load_root(bools_path)
    existing = {}
    for el in bools_root.findall("bool"):
        name = el.get("name")
        if name:
            existing[name] = el
    added_bools = 0
    updated_bools = 0
    for name, value in TARGET_BOOLS:
        el = existing.get(name)
        if el is None:
            el = ET.SubElement(bools_root, "bool", {"name": name})
            el.text = value
            added_bools += 1
        elif (el.text or "").strip() != value:
            el.text = value
            updated_bools += 1

    public_path = os.path.join(values, "public.xml")
    public_root = load_root(public_path)
    public_bool_ids = {}
    used_ids = set()
    max_bool_id = None
    max_type_id = 0
    for el in public_root.findall("public"):
        typ = el.get("type")
        name = el.get("name")
        rid = el.get("id")
        if not rid:
            continue
        try:
            ival = int(rid, 0)
        except ValueError:
            continue
        used_ids.add(ival)
        tid = (ival >> 16) & 0xFF
        if tid > max_type_id:
            max_type_id = tid
        if typ == "bool" and name:
            public_bool_ids[name] = ival
            if max_bool_id is None or ival > max_bool_id:
                max_bool_id = ival
    if max_bool_id is None:
        # no bool type in public.xml yet: allocate the next type id after the last one
        next_type = max_type_id + 1
        max_bool_id = 0x7F000000 | (next_type << 16)
    added_public = 0
    for name, _ in TARGET_BOOLS:
        if name in public_bool_ids:
            continue
        rid = max_bool_id + 1
        while rid in used_ids:
            rid += 1
        max_bool_id = rid
        used_ids.add(rid)
        public_bool_ids[name] = rid
        el = ET.Element("public", {"type": "bool", "name": name, "id": "0x%08x" % rid})
        children = list(public_root)
        insert_at = len(children)
        for idx, child in enumerate(children):
            if child.get("type") == "bool":
                insert_at = idx + 1
        public_root.insert(insert_at, el)
        added_public += 1

    changed = 1 if (added_bools or updated_bools or added_public) else 0
    if changed:
        write_tree(bools_root, bools_path)
        write_tree(public_root, public_path)
    print("changed=%d added_bools=%d updated_bools=%d added_public=%d"
          % (changed, added_bools, updated_bools, added_public))
    return 0


if __name__ == "__main__":
    sys.exit(main())
