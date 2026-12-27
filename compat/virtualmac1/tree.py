#!/usr/bin/env python3
"""tree.py BUILD: how the volume of the system cryptex is laid out."""
import struct, sys
from look import cryptex, volume

e, im, v = volume(sys.argv[1])
w = cryptex(im)
s = w.raw_super
print("features", [hex(x) for x in struct.unpack_from("<3Q", s, 40)], "types", [hex(x) for x in struct.unpack_from("<3I", s, 116)], "omap, root, extents, snap", struct.unpack_from("<4Q", s, 128), "files", struct.unpack_from("<6Q", s, 184), "fext", hex(struct.unpack_from("<Q", s, 1032)[0]), hex(struct.unpack_from("<I", s, 1040)[0]))
b = w.raw(w.where(w.root))
print("root node", b[24:64].hex())
n = 0
for k, x in w.scan(w.root, w.where, (0, 0), (1 << 60, 15), lambda k: ((h := struct.unpack_from("<Q", k)[0]) & (1 << 60) - 1, h >> 60)):
    print(k[:40].hex(), x[:24].hex())
    n += 1
    if n > 25:
        break
