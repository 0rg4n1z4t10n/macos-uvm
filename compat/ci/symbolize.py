#!/usr/bin/env python3
"""symbolize.py COLLECTION ADDRESS...: driver, function and the bytes around each address (hexadecimal, not slid)."""
import struct, sys

b = open(sys.argv[1], "rb").read()


def commands(at):
    n = struct.unpack_from("<I", b, at + 16)[0]
    p = at + 32
    for _ in range(n):
        cmd, size = struct.unpack_from("<2I", b, p)
        yield cmd, p
        p += size


entries = []
for cmd, p in commands(0):
    if cmd & 0x7FFFFFFF == 0x35:
        vm, off, name = struct.unpack_from("<2QI", b, p + 8)
        entries.append((b[p + name:b.index(b"\0", p + name)].decode(), off))
for text in sys.argv[2:]:
    want, best = int(text, 16), None
    for name, off in entries:
        for cmd, p in commands(off):
            if cmd == 0x19:
                va, vs, fo = struct.unpack_from("<3Q", b, p + 24)
                if va <= want < va + vs:
                    best = name, off, b[p + 8:p + 24].rstrip(b"\0").decode(), va, fo
    if not best:
        print("%x: in none of %d parts" % (want, len(entries)))
        continue
    name, off, seg, va, fo = best
    symbols = []
    for cmd, p in commands(off):
        if cmd == 2:
            so, n, st, _ = struct.unpack_from("<4I", b, p + 8)
            for i in range(n):
                sx, ty, _, _, v = struct.unpack_from("<IBBHQ", b, so + 16 * i)
                if v and v <= want and not ty & 0xE0:
                    symbols.append((v, b[st + sx:b.index(b"\0", st + sx)].decode("utf-8", "replace")))
    symbols.sort()
    print("%x: %s %s+0x%x" % (want, name, seg, want - va), *(["%s+0x%x" % (s, want - v) for v, s in symbols[-1:]] or ["no symbols"]))
    print("  bytes from -420:", b[fo + want - va - 420:fo + want - va + 60].hex())
