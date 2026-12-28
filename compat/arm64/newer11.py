#!/usr/bin/env python3
"""newer11.py OLD NEW: what the library caches of a newer macOS 11 have that an older one's lack, full system and recovery: whole libraries, and in those for graphics each function and class. Names only."""
import re, struct, sys
from look import open_disk, volume
lib11 = {"__name__": "lib11"}
exec(open("lib11.py").read().split("\n_, im, v = volume")[0], lib11)
CACHE = "/System/Library/dyld/dyld_shared_cache_arm64e"
WANT = re.compile(r"/(Metal|IOGPU|IOSurface|IOMobileFramebuffer|SkyLight|CoreDisplay|QuartzCore|MetalSerializer|IOAccelerator|MTLCompiler|GPUCompiler|libGPUCompiler\w*|MetalTools|CoreGraphics|GPUWrangler|libAppleParavirt\w*|libMTL\w*)(\.dylib)?$")


def held(build):
    _, im, v = volume(build)
    base = open_disk(im, next(n for n in im.files if n.endswith("arm64eBaseSystem.dmg")))
    out = []
    for w in (v, base):
        c = lib11["Held"](w, CACHE)
        at, n = struct.unpack("<2I", c.read(24, 8))
        out.append((c, [c.text(struct.unpack("<3Q2I", c.read(at + 32 * i, 32))[3]) for i in range(n)]))
    return out


def names(c, path):
    l = lib11["Library"](c, path[1:])
    return {re.sub(r"(\.cold)?\.\d+$", "", n) for n in l.names.values() if not re.search(r"block_invoke|OUTLINED|GCC_except|_block_literal|copy_helper|destroy_helper|\.cold|^l_|^___unnamed|_descriptor_tmp", n)}


old, new = (held(b) for b in sys.argv[1:3])
for i, what in enumerate(("full system", "recovery")):
    (a, x), (b, y) = old[i], new[i]
    print("##", what, sys.argv[1], len(x), "libraries,", sys.argv[2], len(y))
    print("  only in the newer:", sorted(p for p in set(y) - set(x) if not re.search("/iOSSupport/", p)))
    print("  only in the older:", sorted(set(x) - set(y))[:20])
    if i:
        continue
    for p in sorted(p for p in set(x) & set(y) if WANT.search(p)):
        m, n = names(a, p), names(b, p)
        if n - m:
            print("  NEW IN", p.split("/")[-1], len(n - m), "gone", len(m - n), sorted(n - m, key=lambda s: (s[0] == "_" and "_block" in s, s))[:46])
