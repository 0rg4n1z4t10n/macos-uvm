#!/usr/bin/env python3
"""kernels.py BUILD: the kernels on a build's system disk, and what a kernel for virtual Macs there says of itself."""
import collections, re, struct, sys
from look import slices, volume
from names_re import names

e, im, v = volume(sys.argv[1])
d = v.dir(v.find("/System/Library/Kernels")[0])
print("##", e["version"], e["build"], e["date"], {n: v.size(i) for n, (i, k) in sorted(d.items()) if k == 8})
exts = v.dir(v.find("/System/Library/Extensions")[0])
print("  drivers", sorted(n[:-5] for n in exts if re.search(r"virt|vmapple|gic|psci|pvpanic", n, re.I) and n.endswith(".kext")))
for n in d:
    if "vmapple" in n:
        b = v.content(d[n][0])
        c, p, segs = struct.unpack_from("<I", b, 16)[0], 32, []
        for _ in range(c):
            cmd, size = struct.unpack_from("<2I", b, p)
            if cmd == 0x19:
                segs.append((b[p + 8:p + 24].rstrip(b"\0").decode(), *[hex(x) for x in struct.unpack_from("<2Q", b, p + 24)]))
            if cmd == 0x1B:
                print("  uuid", b[p + 8:p + 24].hex())
            p += size
        print("  ", n, slices(b), sorted(set(re.findall(rb"Darwin Kernel Version [ -~]+", b))), segs)
        print("  ", sorted(names(b))[:60])
        calls = collections.Counter()
        for (w,) in struct.iter_unpack("<I", b[:len(b) & ~3]):
            if w & 0xFFE0001F == 0xD4000002:
                calls["hvc"] += 1
            elif w & 0xFFFFFC00 in (0x00201400, 0x00201000) or w in (0x00201420,):
                calls["genter"] += 1
        print("  calls", dict(calls), "texts", [t for t in (b"gicd_", b"GIC", b"virtual_timeout", b"Unsupported", b"vti", b"PL011", b"uart,", b"psci") if t in b])
print("read", im.read >> 20, "MB")
