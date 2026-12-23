#!/usr/bin/env python3
"""fatinfo.py FILE: slices of a kernel or kernel cache, and how they are packed."""
import struct, sys

d = open(sys.argv[1], "rb").read()
print(sys.argv[1], len(d), d[:16].hex())
n = struct.unpack(">I", d[4:8])[0] if d[:4] == b"\xca\xfe\xba\xbe" else 0
for i in range(n) if n else [None]:
    if i is None:
        o, size, cpu = 0, len(d), 0
    else:
        cpu, sub, o, size, al = struct.unpack_from(">IIIII", d, 8 + 20 * i)
    h = d[o:o + 384]
    line = "slice cpu %#x offset %d size %d: %s" % (cpu, o, size, h[:32].hex())
    if h[:8] == b"complzss":
        adler, plain, packed, version = struct.unpack_from(">IIII", h, 8)
        line += " lzss plain %d packed %d version %d magic %s" % (plain, packed, version, d[o + 384:o + 392].hex())
    print(line)
