#!/usr/bin/env python3
"""Copy the APFS driver for UEFI that an APFS container carries (its "jumpstart") out of a raw
GPT disk image: apfsjs.py IMAGE [OUT]. Exits with 1 if there is none."""
import struct, sys

APFS = bytes.fromhex("ef57347c0000aa11aa1100306543ecac")


def driver(f):
    f.seek(512 + 72)
    table, count, size = struct.unpack("<QII", f.read(16))
    for i in range(count):
        f.seek(table * 512 + i * size)
        e = f.read(size)
        if e[:16] != APFS:
            continue
        base = struct.unpack_from("<Q", e, 32)[0] * 512
        f.seek(base)
        nx = f.read(4096)
        if nx[32:36] != b"NXSB":
            continue
        block, at = struct.unpack_from("<I", nx, 36)[0], struct.unpack_from("<Q", nx, 1272)[0]
        if not at:
            continue
        f.seek(base + at * block)
        js = f.read(block)
        if js[32:36] != b"JSDR":
            continue
        length, extents = struct.unpack_from("<II", js, 40)
        data = b""
        for x in range(extents):
            start, blocks = struct.unpack_from("<QQ", js, 176 + 16 * x)
            f.seek(base + start * block)
            data += f.read(blocks * block)
        return data[:length]


with open(sys.argv[1], "rb") as f:
    d = driver(f)
if not d:
    sys.exit("%s: no APFS driver in the container" % sys.argv[1])
if len(sys.argv) > 2:
    with open(sys.argv[2], "wb") as f:
        f.write(d)
print("%s: APFS driver, %d bytes, %s" % (sys.argv[1], len(d), "PE" if d[:2] == b"MZ" else "not a PE file"))
