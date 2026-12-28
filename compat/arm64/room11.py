#!/usr/bin/env python3
"""room11.py BUILD GIVER...: the methods of the VM graphics card's Metal device in the bundle of each GIVER that also exist in the classes above it (IOGPU and Metal of BUILD), with both answers, and the free room in the bundle's header. Names and numbers only."""
import os, re, struct, sys
from kexts import arm64e
from look import volume
from lifted import Cache, commands, lib11
from answer11 import E, F, Loose, Shared, classes, source

cache = Cache(lib11["Held"](volume(sys.argv[1])[2], F + "dyld/dyld_shared_cache_arm64e"))
above = {}
for p, c in ((F + "Frameworks/Metal.framework/Versions/A/Metal", "_MTLDevice"), (next(p for p in cache.images if p.endswith("/IOGPU")), "IOGPUMetalDevice")):
    x = Shared(cache, p)
    for n, _, got, fields in classes(x):
        if n == c: above.update({m: (n, source(x, va, fields)) for m, va in got})
name = "AppleParavirtGPUMetalIOGPUFamily"
for giver in sys.argv[2:]:
    b = arm64e(volume(giver)[2].open(E + name + ".bundle/Contents/MacOS/" + name)); x = Loose(b)
    first = min(struct.unpack_from("<I", s, 48)[0] for k, c in commands(b) if k == 0x19 for s in [c[72 + 80 * i:152 + 80 * i] for i in range(struct.unpack_from("<I", c, 64)[0])] if struct.unpack_from("<I", s, 48)[0])
    end = 32 + struct.unpack_from("<I", b, 20)[0]
    print("## %s: %d bytes free after the load commands, %d names bound, libraries %s" % (giver, first - end, len(x.imports), " ".join(c[struct.unpack_from("<I", c, 8)[0]:].split(b"\0")[0].decode().split("/")[-1] for k, c in commands(b) if k == 0xC)))
    for n, sup, got, fields in classes(x):
        if not n.endswith("Device"): continue
        print("## %s %s < %s: %d methods, %d of them also above; isFramebufferReadSupported: %s" % (giver, n, sup, len(got), sum(m in above for m, _ in got), next((source(x, va, fields) for m, va in got if m == "isFramebufferReadSupported"), "not here")))
        for m, va in got:
            a = source(x, va, fields)
            if m in above and "always" in a + above[m][1]: print("## %s   %s: %s, above (%s): %s" % (giver, m, a[:60], above[m][0], above[m][1][:60]))
            elif "always" in a: print("## %s   %s: %s, not above" % (giver, m, a))
