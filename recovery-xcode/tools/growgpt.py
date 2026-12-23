#!/usr/bin/env python3
"""growgpt.py IMAGE: move the backup GPT to the end of a raw image that grew."""
import struct, sys, zlib

with open(sys.argv[1], "r+b") as f:
    f.seek(0, 2)
    last = f.tell() // 512 - 1
    f.seek(512)
    h = bytearray(f.read(512))
    assert h[:8] == b"EFI PART", "no GPT"
    size, = struct.unpack_from("<I", h, 12)
    entries_lba, count, esize = struct.unpack_from("<QII", h, 72)
    f.seek(entries_lba * 512)
    table = f.read(count * esize)
    blocks = (len(table) + 511) // 512
    f.seek(0)
    mbr = bytearray(f.read(512))
    if mbr[450] == 0xEE:
        struct.pack_into("<I", mbr, 458, min(last, 0xFFFFFFFF))
        f.seek(0)
        f.write(mbr)

    def header(mine, other, entries):
        b = bytearray(h)
        struct.pack_into("<QQ", b, 24, mine, other)
        struct.pack_into("<Q", b, 48, last - blocks - 1)
        struct.pack_into("<Q", b, 72, entries)
        struct.pack_into("<I", b, 88, zlib.crc32(table))
        struct.pack_into("<I", b, 16, 0)
        struct.pack_into("<I", b, 16, zlib.crc32(bytes(b[:size])))
        return b

    f.seek(512)
    f.write(header(1, last, entries_lba))
    f.seek((last - blocks) * 512)
    f.write(table)
    f.seek(last * 512)
    f.write(header(last, 1, last - blocks))
print("GPT now covers %d sectors" % (last + 1))
