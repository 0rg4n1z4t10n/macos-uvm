#!/usr/bin/env python3
"""vectors11.py KERNEL...: tables of 12 or more branches, 128 bytes apart, that could be a kernel's exception vectors; where each leads, who takes its address and what follows."""
import struct, sys


def sx(v, bits):
    return v - (1 << bits) if v >> (bits - 1) & 1 else v


for name in sys.argv[1:]:
    k = open(name, "rb").read()
    n, off = struct.unpack_from("<I", k, 16)[0], 32
    print("##", name)
    for _ in range(n):
        kind, size = struct.unpack_from("<II", k, off)
        if kind == 0x19:
            seg = k[off + 8:off + 24].rstrip(b"\0").decode()
            va, vs, fo, fs = struct.unpack_from("<QQQQ", k, off + 24)
            prot = struct.unpack_from("<I", k, off + 60)[0]
            if prot & 4:
                w = memoryview(k[fo:fo + fs // 4 * 4]).cast("I")
                tables = {}
                for i in range(0, len(w) - 512, 0x800 // 4):
                    if all(w[i + 32 * j] >> 26 == 5 for j in range(12)):
                        tables[va + i * 4] = [i * 4 + 0x80 * j + 4 * sx(w[i + 32 * j] & 0x3FFFFFF, 26) for j in range(16)]
                uses = {t: [] for t in tables}
                for i in range(len(w) - 4):
                    a, b = w[i], w[i + 1]
                    if a & 0x9F000000 == 0x90000000 and b & 0xFFC00000 == 0x91000000 and b >> 5 & 31 == a & 31:
                        at = (va + 4 * i & ~0xFFF) + (sx((a >> 5 & 0x7FFFF) << 2 | a >> 29 & 3, 21) << 12) + (b >> 10 & 0xFFF)
                        if at in uses:
                            then = ["msr" if x >> 20 == 0xD51 else "bl" if x >> 26 == 0x25 else "add" if x >> 24 == 0x8B else "sub" if x >> 24 == 0xCB else "other" for x in w[i + 2:i + 7]]
                            uses[at].append((hex(4 * i), then))
                for t, to in tables.items():
                    first = [w[x // 4] == 0xA9BF07E0 for x in to[:12]]
                    print(seg, hex(t - va), "leads to", [hex(x) for x in to[:12]], "to itself", sum(x == t - va + 0x80 * j for j, x in enumerate(to[:12])), "starting with stp x0, x1:", first, "taken at", uses[t])
        off += size
