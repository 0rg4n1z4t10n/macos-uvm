#!/usr/bin/env python3
"""netkey-room.py COLLECTION: the unused bytes where netkey.py could put its second check (it needs 32 and the key's length)."""
import struct, sys

with open(sys.argv[1], "rb") as f:
    k = f.read()
DRIVERS = ["com.apple.iokit.IONetworkingFamily", "com.apple.iokit.IOPCIFamily", "com.apple.iokit.IOStorageFamily", "com.apple.kernel"]


def commands(h):
    at = h + 32
    for _ in range(struct.unpack_from("<I", k, h + 16)[0]):
        cmd, size = struct.unpack_from("<2I", k, at)
        yield cmd, at
        at += size


for cmd, at in commands(0):
    if cmd != 0x80000035:
        continue
    header, n = struct.unpack_from("<QI", k, at + 16)
    name = k[at + n:k.index(b"\0", at + n)].decode()
    if name not in DRIVERS:
        continue
    end = header + 32 + struct.unpack_from("<I", k, header + 20)[0]
    for c, s in commands(header):
        if c != 0x19 or not struct.unpack_from("<I", k, s + 60)[0] & 4 or not struct.unpack_from("<I", k, s + 64)[0]:
            continue
        va, _, fo, fs = struct.unpack_from("<4Q", k, s + 24)
        sections = [struct.unpack_from("<2QI", k, s + 72 + 80 * i + 32) for i in range(struct.unpack_from("<I", k, s + 64)[0])]
        first, last = min(x[2] for x in sections), max(x[2] + x[1] for x in sections)
        after = -last & 4095
        print("ROOM %s %s: %d before its code%s, %d after it in the last page, %s" % (name, k[s + 8:s + 24].rstrip(b"\0").decode(),
              first - (end if fo == header else fo), "" if fo == header else " (no commands there)", after, "all zero" if not any(k[last:last + after]) else "in use"))
