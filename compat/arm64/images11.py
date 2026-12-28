#!/usr/bin/env python3
"""images11.py PATTERN BUILD...: which libraries of the arm64e library cache of the full system have a path that fits PATTERN. Paths only."""
import re, struct, sys
from look import volume
lib11 = {"__name__": "lib11"}
exec(open("lib11.py").read().split("\n_, im, v = volume")[0], lib11)
for build in sys.argv[2:]:
    v = volume(build)[2]
    c = lib11["Held"](v, "/System/Library/dyld/dyld_shared_cache_arm64e")
    at, n = struct.unpack("<2I", c.read(24, 8))
    all_ = [(va, c.text(p)) for va, _, _, p, _ in (struct.unpack("<3Q2I", c.read(at + 32 * i, 32)) for i in range(n))]
    print("##", build, n, "libraries")
    for _, p in all_:
        if re.search(sys.argv[1], p):
            print("  ", p)
    for d in v.dir(v.find("/System/Library/Extensions")[0]):
        if re.search("[Pp]aravirt", d):
            print("   on the disk:", d)
