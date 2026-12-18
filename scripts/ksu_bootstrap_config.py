#!/usr/bin/env python3
"""Add fs_config/file_contexts entries for the KernelSU ksud bootstrap files.

kernel_install_ksud_bootstrap() adds /system/bin/ksud,
/system/bin/ksu-bootstrap.sh and /system/etc/init/ksu-bootstrap.rc to the
extracted port system tree after extract/configfix. Without config entries
e2fsdroid/mkfs.erofs either fail the lookup or pack them root:root with a
guessed label. The keys follow the canonical configfix format (partition name
plus the path relative to the extracted partition tree).

Usage:
    ksu_bootstrap_config.py <root>
"""

import os
import re
import sys

ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")

# device path (image root -> mounted at /), fs_config value, SELinux label
FILES = (
    ("system/bin/ksud", "0 0 0755", "u:object_r:system_file:s0"),
    ("system/bin/ksu-bootstrap.sh", "0 0 0755", "u:object_r:system_file:s0"),
    ("system/etc/init/ksu-bootstrap.rc", "0 0 0644", "u:object_r:system_file:s0"),
)


def escape(key):
    return ESCAPE.sub(r"\\\1", key)


def read_lines(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read().splitlines()


def write_lines(path, lines):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


def upsert(lines, key, value, is_contexts):
    """Set key -> value, dropping duplicate old entries; return (lines, changed)."""
    rendered = escape(key) if is_contexts else key
    out = []
    found = False
    changed = False
    for line in lines:
        stripped = line.strip()
        if stripped and not stripped.startswith("#"):
            token = stripped.split(None, 1)[0]
            if is_contexts:
                token = token.replace("\\", "")
            if token == key:
                if not found:
                    new_line = rendered + " " + value
                    out.append(new_line)
                    if new_line != line:
                        changed = True
                    found = True
                else:
                    changed = True
                continue
        out.append(line)
    if not found:
        out.append(rendered + " " + value)
        changed = True
    return out, changed


def main(argv):
    if len(argv) != 2:
        print("usage: ksu_bootstrap_config.py <root>", file=sys.stderr)
        return 2
    root = argv[1]
    fs_path = os.path.join(root, "config", "system_fs_config")
    fc_path = os.path.join(root, "config", "system_file_contexts")
    for label, path in (("fs_config", fs_path), ("file_contexts", fc_path)):
        if not os.path.isfile(path):
            print("ksu-bootstrap: %s missing: %s" % (label, path), file=sys.stderr)
            return 1
    base = os.path.join(root, "system")
    fs_lines = read_lines(fs_path)
    fc_lines = read_lines(fc_path)
    added_fs = 0
    added_fc = 0
    for image_path, fs_value, label in FILES:
        # extracted system trees can be nested (base/system/...) or flat
        nested = os.path.join(base, image_path)
        flat = os.path.join(base, image_path.split("/", 1)[1])
        full = nested if os.path.isfile(nested) else flat
        if not os.path.isfile(full):
            print("ksu-bootstrap: missing %s in the system tree" % image_path, file=sys.stderr)
            return 1
        rel = os.path.relpath(full, base).replace(os.sep, "/")
        fs_key = "system/" + rel
        fc_key = "/" + fs_key
        fs_lines, changed_fs = upsert(fs_lines, fs_key, fs_value, False)
        fc_lines, changed_fc = upsert(fc_lines, fc_key, label, True)
        added_fs += int(changed_fs)
        added_fc += int(changed_fc)
    if added_fs:
        write_lines(fs_path, fs_lines)
    if added_fc:
        write_lines(fc_path, fc_lines)
    print("ksu-bootstrap: system: updated %d fs_config, %d file_contexts entries"
          % (added_fs, added_fc))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
