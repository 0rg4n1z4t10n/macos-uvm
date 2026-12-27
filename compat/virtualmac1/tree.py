#!/usr/bin/env python3
"""tree.py BUILD: how the volume of the system cryptex is laid out."""
import struct, sys
from look import cryptex, volume

e, im, v = volume(sys.argv[1])
w = cryptex(im)
s = w.raw_super
print("features", [hex(x) for x in struct.unpack_from("<3Q", s, 40)], "types", [hex(x) for x in struct.unpack_from("<3I", s, 116)], "omap, root, extents, snap", struct.unpack_from("<4Q", s, 128), "files", struct.unpack_from("<6Q", s, 184), "fext", hex(struct.unpack_from("<Q", s, 1032)[0]), hex(struct.unpack_from("<I", s, 1040)[0]))
b = w.raw(w.where(w.root))
t = struct.unpack_from("<Q", w.raw(struct.unpack_from("<Q", s, 128)[0]), 48)[0]
print("volume's change", struct.unpack_from("<Q", s, 16)[0], "map", [(struct.unpack("<2Q", k), v.hex()) for k, v in w.scan(t, lambda o: o, (3645, 0), (3647, 1 << 63), lambda k: struct.unpack_from("<2Q", k))], w.raw(t)[24:64].hex())
level, items = w.node(b)
print("root node", b[24:64].hex(), level, [(k.hex(), x[:8].hex()) for k, x in items])
print("info", hex(struct.unpack_from("<I", b, 4096 - 40)[0]), "root", w.root, w.where(w.root))
for k, x in items:
    o = struct.unpack("<Q", x[:8])[0]
    for d in (0, w.root):
        try:
            l, kids = w.node(w.raw(w.where(o + d)))
            print("child", k[:12].hex(), o, "+", d, "->", l, kids[0][0][:12].hex())
        except Exception as f:
            print("child", o, "+", d, repr(f))
n = 0
for k, x in w.scan(w.root, w.where, (0, 0), (1 << 60, 15), lambda k: ((h := struct.unpack_from("<Q", k)[0]) & (1 << 60) - 1, h >> 60)):
    print(k[:40].hex(), x[:24].hex())
    n += 1
    if n > 25:
        break
