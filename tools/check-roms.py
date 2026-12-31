#!/usr/bin/env python3
"""check-roms.py — prove that the graphics firmware we ship is exactly what upstream published.

  tools/check-roms.py <roms dir> <IMAC-EFI-BOOT-SCREEN clone> [<app dir>]

Every .rom under <roms dir> must be byte-identical to the file of that name in the
clone's commit (loose or inside a .rom.zip, read from git, not from the working copy).
Nothing may be missing, and nothing extra may be there — such as firmware made with the
app's own strip / EnableGop tools. With <app dir>, no .rom may exist elsewhere in it.
Exit 1 on any difference.

SPDX-License-Identifier: MIT
"""
import hashlib
import io
import os
import subprocess
import sys
import zipfile

METHOD = {"EnableGop": "EG"}                    # upstream folder -> ours (see fetch-roms.sh)
FOLDERS = {"GOP", "EG", "EnableGop", "EG2", "UGA", "LVDS", "ORIG", "Apple"}


def upstream(clone, rev="HEAD"):
    """{"GOP/x.rom": {sha256}} for every ROM in a commit of the clone."""
    def git(*a):
        return subprocess.run(["git", "-C", clone, *a], check=True, stdout=subprocess.PIPE).stdout
    out = {}
    for path in git("ls-tree", "-r", "-z", "--name-only", rev).decode().split("\0"):
        top, name = path.split("/")[0], path.rsplit("/", 1)[-1]
        low = name.lower()
        if top not in FOLDERS or name.startswith("._") or not low.endswith((".rom", ".rom.zip")):
            continue
        data = git("cat-file", "blob", f"{rev}:{path}")
        if low.endswith(".zip"):
            z = zipfile.ZipFile(io.BytesIO(data))
            files = [(n.rsplit("/", 1)[-1], z.read(n)) for n in z.namelist()
                     if n.lower().endswith(".rom") and not n.rsplit("/", 1)[-1].startswith("._")]
        else:
            files = [(name, data)]
        for n, d in files:
            out.setdefault(f"{METHOD.get(top, top)}/{n}", set()).add(hashlib.sha256(d).hexdigest())
    return out


def roms(root):
    for d, _, fs in os.walk(root):
        for f in fs:
            if f.lower().endswith(".rom"):
                yield os.path.join(d, f)


def main(argv):
    if len(argv) not in (3, 4):
        print(__doc__, file=sys.stderr)
        return 64
    want, bad, seen = upstream(argv[2]), [], set()
    for p in roms(argv[1]):
        rel = os.path.relpath(p, argv[1])
        seen.add(rel)
        with open(p, "rb") as f:
            h = hashlib.sha256(f.read()).hexdigest()
        if rel not in want:
            bad.append(f"not an upstream ROM: {rel}")
        elif h not in want[rel]:
            bad.append(f"differs from upstream: {rel}")
    bad += [f"missing: {r}" for r in sorted(set(want) - seen)]
    if len(argv) == 4:
        inside = os.path.realpath(argv[1]) + os.sep
        bad += [f"firmware outside the library: {p}" for p in roms(argv[3]) if not os.path.realpath(p).startswith(inside)]
    if bad:
        print("✗ the ROM library isn't an exact copy of upstream's:\n  " + "\n  ".join(bad), file=sys.stderr)
        return 1
    print(f"✓ all {len(seen)} ROMs are byte-identical to upstream's")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
