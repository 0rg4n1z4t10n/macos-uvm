#!/usr/bin/env python3
"""List what is in a firmware image built from UvmPkg, with sizes.

Usage: fwsize.py BHYVE-uvm.fd [EDK2_TREE...]   (names as in fwmarks.py)
"""
import os, struct, sys
sys.dont_write_bytecode = True
from fwmarks import names

TYPES = {0x01: "raw", 0x03: "SEC", 0x05: "DXE core", 0x07: "driver", 0x09: "application", 0x0B: "volume"}

def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    image = open(sys.argv[1], "rb").read()
    here = os.path.dirname(os.path.abspath(__file__))
    roots = sys.argv[2:] or [r for r in (os.environ.get("EDK2"), os.environ.get("WORKSPACE")) if r]
    known = names([os.path.join(here, "UvmPkg")] + roots)
    base, at = (1 << 32) - len(image), 0
    while at < len(image):
        if image[at + 40:at + 44] != b"_FVH":
            at += 0x1000
            continue
        length, header, ext = struct.unpack_from("<Q8xH2xH", image, at + 32)
        pos = at + header
        if ext:
            pos = at + ext + struct.unpack_from("<16xI", image, at + ext)[0]
        used, rows = 0, []
        while pos + 24 <= at + length:
            pos = at + ((pos - at + 7) & ~7)
            size = int.from_bytes(image[pos + 20:pos + 23], "little")
            if size in (0, 0xFFFFFF):
                break
            kind = image[pos + 18]
            if kind != 0xF0:
                guid = struct.unpack_from("<I", image, pos)[0]
                rows.append((size, TYPES.get(kind, "%#x" % kind), known.get(guid, "%08x" % guid)))
            used += size
            pos += size
        print("volume at %#x: %d KB, %d KB used" % (base + at, length >> 10, used >> 10))
        for size, kind, name in sorted(rows, reverse=True):
            print("%9d  %-9s %s" % (size, kind, name))
        at += length

main()
