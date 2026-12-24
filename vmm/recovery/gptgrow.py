#!/usr/bin/env python3
"""Grow a raw disk image and the space its GPT offers, not the partitions: gptgrow.py IMAGE BYTES"""
import struct, sys, zlib

SECTOR = 512
HEADER = "<8sIIIIQQQQ16sQIII"


def main(path, size):
    size -= size % (1 << 20)
    with open(path, "r+b") as f:
        f.seek(SECTOR)
        h = list(struct.unpack(HEADER, f.read(struct.calcsize(HEADER))))
        sig, _, hsize, _, _, _, _, first, _, _, table, count, esize, _ = h
        if sig != b"EFI PART" or hsize != 92:
            sys.exit("%s: no GPT with %d-byte sectors" % (path, SECTOR))
        f.seek(table * SECTOR)
        entries = f.read(count * esize)
        tsectors = -(-count * esize // SECTOR)
        end = size // SECTOR - 1
        usable = end - tsectors - 1
        if usable <= h[8]:
            sys.exit("%s: already that large" % path)
        f.truncate(size)

        def header(here, other, at):
            v = list(h)
            v[3], v[5], v[6], v[8], v[10], v[13] = 0, here, other, usable, at, zlib.crc32(entries)
            v[3] = zlib.crc32(struct.pack(HEADER, *v))
            return struct.pack(HEADER, *v).ljust(SECTOR, b"\0")

        for at, data in ((1, header(1, end, table)),
                         (end - tsectors, entries), (end, header(end, 1, end - tsectors))):
            f.seek(at * SECTOR)
            f.write(data)
        f.seek(446)
        mbr = f.read(16)
        if mbr[4] == 0xee:
            f.seek(446 + 12)
            f.write(struct.pack("<I", min(end, 0xffffffff)))


main(sys.argv[1], int(sys.argv[2]))
