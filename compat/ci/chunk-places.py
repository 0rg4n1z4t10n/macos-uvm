#!/usr/bin/env python3
"""chunk-places.py KERNEL: where the kernel compares or adds 1 GB of pages near a use of vm_page_free_count, by function."""
import bisect, struct, sys

with open(sys.argv[1], "rb") as f:
    k = f.read()


def commands(h):
    at = h + 32
    for _ in range(struct.unpack_from("<I", k, h + 16)[0]):
        cmd, size = struct.unpack_from("<2I", k, at)
        yield cmd, at
        at += size


name = lambda at: k[at:k.index(b"\0", at)].decode("latin1")
header = 0
for cmd, at in commands(0):
    if cmd == 0x80000035:
        offset, n = struct.unpack_from("<QI", k, at + 16)
        header = offset if name(at + n) == "com.apple.kernel" else header
symbols = {}
for cmd, at in commands(header):
    if cmd == 2:
        so, count, st, size = struct.unpack_from("<4I", k, at + 8)
        for i in range(count):
            x, t, _, _, v = struct.unpack_from("<IBBHQ", k, so + 16 * i)
            if t & 0xEE == 0xE and x < size:
                symbols[v] = name(st + x)
order = sorted(symbols)
free = next((v for v, n in symbols.items() if n == "_vm_page_free_count"), 0)
inside = next((v for v, n in symbols.items() if n == "_vm_free_delayed_pages"), 0)
for cmd, at in commands(header):
    if cmd != 0x19:
        continue
    va, _, fo, fs = struct.unpack_from("<4Q", k, at + 24)
    if not va <= inside < va + fs:
        continue
    code = k[fo:fo + fs]
    for value in (0x40000, 0x3FFFF):
        i = -1
        while (i := code.find(struct.pack("<I", value), i + 1)) >= 0:
            near = [j - i for j in range(max(i - 64, 0), min(i + 64, len(code) - 4)) if va + j + 4 + struct.unpack_from("<i", code, j)[0] in (free, free - 4)]
            if near:
                s = order[bisect.bisect_right(order, va + i) - 1]
                print("PLACE %s+%#x value %#x, vm_page_free_count %s bytes away" % (symbols[s], va + i - s, value, near))
