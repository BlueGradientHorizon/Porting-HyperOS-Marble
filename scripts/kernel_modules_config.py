#!/usr/bin/env python3
"""Add fs_config/file_contexts entries for the kernel modules copied from a
Melt-like AnyKernel3 installer into an extracted partition tree.

The vendor_dlkm image is repacked from the extracted base tree. The base config
already has entries for the stock modules, but a Melt installer can add or
rename modules (and metadata files such as modules.options). Without config
entries mkfs.erofs/e2fsdroid either fail or label the new files with defaults.
The values are copied from a stock module in the same directory (all modules in
lib/modules are root:root 0644 and vendor_file); safe fallbacks are used if the
stock config has no reference entry.

Usage:
    kernel_modules_config.py <root> <partition> [rel_dir]
"""
import os
import re
import sys

ESCAPE = re.compile(r"([^-_/a-zA-Z0-9])")


def escape(key):
    return ESCAPE.sub(r"\\\1", key)


def read_lines(path):
    with open(path, encoding="utf-8", errors="replace") as f:
        return f.read().splitlines()


def write_lines(path, lines):
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


def main(argv):
    if len(argv) not in (3, 4):
        print("usage: kernel_modules_config.py <root> <partition> [rel_dir]", file=sys.stderr)
        return 2
    root, part = argv[1], argv[2]
    rel_dir = (argv[3] if len(argv) == 4 else "lib/modules").strip("/")
    fs_path = os.path.join(root, "config", part + "_fs_config")
    fc_path = os.path.join(root, "config", part + "_file_contexts")
    tree = os.path.join(root, part, rel_dir)
    for label, path, want_dir in (("fs_config", fs_path, False),
                                 ("file_contexts", fc_path, False),
                                 ("module directory", tree, True)):
        ok = os.path.isdir(path) if want_dir else os.path.isfile(path)
        if not ok:
            print("kernel-modules: %s missing: %s" % (label, path), file=sys.stderr)
            return 1

    fs_lines = read_lines(fs_path)
    fc_lines = read_lines(fc_path)

    fs_existing = set()
    for line in fs_lines:
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        token = s.split(None, 1)[0]
        fs_existing.add(token.replace("\\", "").lstrip("/"))
    fc_existing = set()
    for line in fc_lines:
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        token = s.split(None, 1)[0]
        fc_existing.add(token.replace("\\", ""))

    fs_prefix = "%s/%s/" % (part, rel_dir)
    fc_prefix = "/%s/%s/" % (part, rel_dir)
    ref_fs = None
    for line in fs_lines:
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        parts = s.split(None, 1)
        key = parts[0].replace("\\", "").lstrip("/")
        if len(parts) == 2 and key.startswith(fs_prefix):
            ref_fs = parts[1]
            break
    ref_fc = None
    for line in fc_lines:
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        parts = s.split(None, 1)
        key = parts[0].replace("\\", "")
        if len(parts) == 2 and key.startswith(fc_prefix):
            ref_fc = parts[1]
            break
    if ref_fs is None:
        ref_fs = "0 0 0644"
    if ref_fc is None:
        ref_fc = "u:object_r:vendor_file:s0"

    added_fs = 0
    added_fc = 0
    part_root = os.path.join(root, part)
    for dirpath, dirnames, filenames in os.walk(tree):
        dirnames.sort()
        filenames.sort()
        entries = [(name, True) for name in dirnames] + [(name, False) for name in filenames]
        for name, is_dir in entries:
            full = os.path.join(dirpath, name)
            rel = os.path.relpath(full, part_root).replace(os.sep, "/")
            fs_key = "%s/%s" % (part, rel)
            fc_key = "/%s/%s" % (part, rel)
            if fs_key not in fs_existing:
                value = "0 0 0755" if is_dir else ref_fs
                fs_lines.append(fs_key + " " + value)
                fs_existing.add(fs_key)
                added_fs += 1
            if fc_key not in fc_existing:
                fc_lines.append(escape(fc_key) + " " + ref_fc)
                fc_existing.add(fc_key)
                added_fc += 1

    if added_fs:
        write_lines(fs_path, fs_lines)
    if added_fc:
        write_lines(fc_path, fc_lines)
    print("kernel-modules: %s/%s: added %d fs_config, %d file_contexts entries"
          % (part, rel_dir, added_fs, added_fc))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
