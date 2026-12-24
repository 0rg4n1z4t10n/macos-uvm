#!/usr/bin/env python3
"""kclist.py COLLECTION [KEEP]: the bundles in a kernel collection, with the bytes of their own segments; with KEEP (names, one to a line) only the others."""
import struct, sys

data = open(sys.argv[1], "rb").read()
keep = set(open(sys.argv[2]).read().split()) if len(sys.argv) > 2 else set()


def commands(at):
    count = struct.unpack_from("<I", data, at + 16)[0]
    at += 32
    for _ in range(count):
        cmd, size = struct.unpack_from("<II", data, at)
        yield cmd, size, at
        at += size


for cmd, size, at in commands(0):
    if cmd != 0x80000035:
        continue
    offset, name = struct.unpack_from("<QI", data, at + 16)
    bundle = data[at + name:at + size].split(b"\0")[0].decode()
    if bundle not in keep:
        own = sum(struct.unpack_from("<Q", data, a + 32)[0] for c, _, a in commands(offset)
                  if c == 0x19 and data[a + 8:a + 24].rstrip(b"\0") != b"__LINKEDIT")
        print(own, bundle)
