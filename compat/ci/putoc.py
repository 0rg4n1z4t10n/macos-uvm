#!/usr/bin/env python3
"""putoc.py OPENCORE.raw DISK.raw: copy the FAT volume of one GPT disk over the
first partition of another, so that the guest has a single disk."""
import struct, sys


def first(f):
    f.seek(512)
    h = f.read(92)
    if h[:8] != b"EFI PART":
        raise SystemExit("no GPT")
    f.seek(struct.unpack("<Q", h[72:80])[0] * 512)
    a, b = struct.unpack("<QQ", f.read(48)[32:48])
    return a * 512, (b - a + 1) * 512


with open(sys.argv[1], "rb") as src, open(sys.argv[2], "r+b") as dst:
    (a, n), (b, room) = first(src), first(dst)
    if n > room:
        raise SystemExit("OpenCore volume of %d bytes in a partition of %d" % (n, room))
    src.seek(a)
    dst.seek(b)
    dst.write(src.read(n))
