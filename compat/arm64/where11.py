#!/usr/bin/env python3
"""where11.py BUILD KERNEL ADDRESS...: the exported name of a kernel's function before each address (as in the kernel's own file, without a slide). Runs in the folder compat/virtualmac1. Names only."""
import bisect, struct, sys
from look import volume

_, im, v = volume(sys.argv[1])
b = v.open("/System/Library/Kernels/" + sys.argv[2])
p, names = 32, {}
for _ in range(struct.unpack_from("<I", b, 16)[0]):
    c, s = struct.unpack_from("<2I", b, p)
    if c == 2:
        at, n, text, _ = struct.unpack_from("<4I", b, p + 8)
        for i in range(n):
            x, kind, _, _, value = struct.unpack_from("<IBBHQ", b, at + 16 * i)
            if kind & 0x0E == 0x0E and not kind & 0xE0:
                names[value] = b[text + x:b.index(b"\0", text + x)].decode()
    p += s
places = sorted(names)
print(len(places), "names")
for a in sys.argv[3:]:
    a = int(a, 16)
    i = bisect.bisect_right(places, a) - 1
    print(f"{a:#x} {names[places[i]]} +{a - places[i]:#x}; next {names[places[min(i + 1, len(places) - 1)]]} in {places[min(i + 1, len(places) - 1)] - a:#x}")
