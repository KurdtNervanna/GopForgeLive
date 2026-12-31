#!/usr/bin/env python3
"""Independent checks around OpenCore's vBiosInsert.sh (AMD graphics firmware).

  vbios_check.py inspect <rom> <UEFIRomExtract>
      One JSON line: {"ok": true} or {"ok": false, "code", "error"} when EnableGop must
      not be added: no AMD GOP driver, EnableGop already there, or data right behind the
      drivers, which vBiosInsert.sh would silently move.
  vbios_check.py verify <before> <after> <driver.efi> <UEFIRomExtract>
      Exit 0 only if <after> is <before> plus exactly one new EFI image holding the driver
      in front of the first EFI image, with everything else byte-identical, ending within
      the first 128 KiB. Prints {"end": N}.
  vbios_check.py flashable <built rom> <backup>
      Exit 0 only if <built rom> is an intact option-ROM chain (legacy checksum included)
      with two or more EFI images, no larger than the card's <backup> and for the same PCI ID.

SPDX-License-Identifier: MIT
"""
import json
import os
import subprocess
import sys
import tempfile

LIMIT = 0x20000
AMD_GOP = "AMD GOP".encode("utf-16le")
ENABLEGOP = "MarkUncontrolled".encode("utf-16le")   # in every EnableGop build; not in AMD's or Apple's drivers


class Bad(Exception):
    pass


def u16(b, o):
    return int.from_bytes(b[o:o + 2], "little")


def images(b):
    """[(offset, bytes, is_efi)] of the PCI option-ROM chain, and where it ends."""
    out, o = [], 0
    while True:
        if b[o:o + 2] != b"\x55\xaa" or o + 0x1A > len(b):
            raise Bad(f"no option-ROM image at 0x{o:x}")
        p = o + u16(b, o + 0x18)
        if b[p:p + 4] != b"PCIR" or p + 0x16 > len(b):
            raise Bad(f"no PCIR structure for the image at 0x{o:x}")
        size = u16(b, p + 0x10) * 512
        if not size or o + size > len(b):
            raise Bad(f"bad image length at 0x{o:x}")
        out.append((o, b[o:o + size], b[p + 0x14] == 3))
        o += size
        if b[p + 0x15] & 0x80:
            return out, o


def program(img, tool):
    """The EFI program inside an image, or None if it can't be read."""
    with tempfile.TemporaryDirectory() as d:
        rom, efi = os.path.join(d, "i.rom"), os.path.join(d, "o.efi")
        with open(rom, "wb") as f:
            f.write(img)
        if subprocess.run([tool, rom, efi], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode:
            return None
        with open(efi, "rb") as f:
            return f.read()


def read(p):
    with open(p, "rb") as f:
        return f.read()


def inspect(rom, tool):
    b = read(rom)
    try:
        imgs, end = images(b)
    except Bad as e:
        return {"ok": False, "code": "unsupported", "error": f"this firmware's structure wasn't recognised ({e})"}
    progs = [program(i, tool) or b"" for _, i, efi in imgs if efi]
    if any(ENABLEGOP in p for p in progs):
        return {"ok": False, "code": "has_enablegop", "error": "this firmware already contains EnableGop"}
    if not any(AMD_GOP in p for p in progs):
        return {"ok": False, "code": "no_gop", "error": "this firmware has no AMD GOP driver, and EnableGop needs one"}
    if len(set(b[end:LIMIT])) > 1:
        return {"ok": False, "code": "data_after",
                "error": "there is other data right behind the drivers, which adding EnableGop would move"}
    return {"ok": True}


def verify(before, after, driver, tool):
    a, b, efi = read(before), read(after), read(driver)
    ia, ea = images(a)
    ib, eb = images(b)
    if len(a) != len(b) or a[LIMIT:] != b[LIMIT:]:
        raise Bad("bytes above 128 KiB changed")
    if eb > LIMIT:
        raise Bad("the drivers no longer end within 128 KiB")
    if len(set(a[ea:LIMIT])) > 1 or len(set(b[eb:LIMIT])) > 1:
        raise Bad("data behind the drivers was moved")
    first = next(i for i, im in enumerate(ia) if im[2])
    new = ib[first][1]
    if [im[1] for im in ia] != [im[1] for im in ib[:first] + ib[first + 1:]]:
        raise Bad("an existing image changed")
    if not ib[first][2] or program(new, tool) != efi:
        raise Bad("the new image doesn't contain the EnableGop driver")
    pn, pg = u16(new, 0x18), u16(ia[first][1], 0x18)
    if new[pn + 4:pn + 8] != ia[first][1][pg + 4:pg + 8]:
        raise Bad("the new image has a different PCI ID")
    return eb


def flashable(rom, backup):
    b, k = read(rom), read(backup)
    imgs, end = images(b)
    if end > LIMIT or sum(1 for i in imgs if i[2]) < 2:
        raise Bad("not a complete EnableGop firmware")
    if sum(imgs[0][1]) & 0xFF:
        raise Bad("the legacy image's checksum is wrong")
    first = images(k)[0][0][1]
    pci = [im[u16(im, 0x18) + 4:][:4] for im in (imgs[0][1], first)]
    if len(b) > len(k):       # library ROMs may be shorter than a dump of the whole chip
        raise Bad(f"the file is {len(b)} bytes, but this card's firmware is {len(k)}")
    if pci[0] != pci[1]:
        raise Bad("the file is for a different PCI ID than this card")


def main(argv):
    if len(argv) == 4 and argv[1] == "inspect":
        print(json.dumps(inspect(argv[2], argv[3])))
        return 0
    if len(argv) == 6 and argv[1] == "verify":
        try:
            print(json.dumps({"end": verify(*argv[2:])}))
            return 0
        except (Bad, IndexError, StopIteration) as e:
            print(e, file=sys.stderr)
            return 1
    if len(argv) == 4 and argv[1] == "flashable":
        try:
            flashable(*argv[2:])
            return 0
        except (Bad, IndexError) as e:
            print(f"vbios_check: {e}")
            return 1
    print(__doc__, file=sys.stderr)
    return 64


if __name__ == "__main__":
    sys.exit(main(sys.argv))
