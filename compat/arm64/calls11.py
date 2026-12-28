#!/usr/bin/env python3
"""calls11.py BUILD BUILD DRIVER-IDENTIFIER...: the calls that a driver offers to programs, with the sizes that it insists on, in two releases side by side, and the names that the second release's driver asks for that the first one's kernel and
drivers lack. Names and sizes only."""
import re, struct, sys
builds, wanted, sys.argv = sys.argv[1:3], sys.argv[3:], sys.argv[:2]
import near11
from kexts import arm64e, drivers
from look import volume
E = "/System/Library/Extensions/"


def names(b):
    p, out = 32, set()
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c == 2:
            at, n, t, _ = struct.unpack_from("<4I", b, p + 8)
            for i in range(n):
                x, kind, _, _, _ = struct.unpack_from("<IBBHQ", b, at + 16 * i)
                if kind & 0xE == 0xE and not kind & 0xE0:
                    out.add(b[t + x:b.index(b"\0", t + x)].decode())
        p += s
    return out


def table(d):
    out = []
    for lo, off, size, seg in d.segments:
        if not seg.startswith("__DATA"):
            continue
        for va in range(lo, lo + size - 24, 8):
            n = d.held(va)
            if n and "UserClient" in n and "ZTV" not in n:
                four = struct.unpack_from("<4I", d.b, d.at(va + 8))
                if all(x < 0x10000 or x == 0xFFFFFFFF for x in four) and not d.held(va + 8) and not d.held(va + 16):
                    out.append((n, tuple(-1 if x == 0xFFFFFFFF else x for x in four)))
    return out


def short(n):
    return re.sub(r"^__ZNK?\d+", "", n)[:90]


vs = [volume(b)[2] for b in builds]
kexts = [drivers(v) for v in vs]
first = set()
for n in vs[0].dir(vs[0].find("/System/Library/Kernels")[0]):
    if n in ("kernel.release.t8020", "kernel.release.vmapple", "kernel.release.t8101"):
        first |= names(arm64e(vs[0].open("/System/Library/Kernels/" + n)))
for w in wanted:
    ds = []
    for v, k in zip(vs, kexts):
        near11.v = v
        ds.append(near11.Driver(k[w]["exe"][len(E):]) if w in k else None)
    print("##", w, *builds)
    if all(ds):
        a, b = map(table, ds)
        print("  calls", len(a), len(b), "the same" if a == b else "")
        for i in range(max(len(a), len(b))):
            x, y = a[i] if i < len(a) else ("none", ()), b[i] if i < len(b) else ("none", ())
            if x != y:
                print("   %d: %s %s | %s %s" % (i, short(x[0]), x[1], short(y[0]) if y[0] != x[0] else "", y[1]))
    if ds[1]:
        have, need = set(first), kexts[1][w]["info"].get("OSBundleLibraries") or {}
        for k in need:
            if kexts[0].get(k, {}).get("exe"):
                have |= names(arm64e(vs[0].open(kexts[0][k]["exe"])))
        asks = {n for n in set(ds[1].imports) | set(ds[1].bound.values()) if n}
        print("  the second asks for %d names, the first's kernel and drivers lack:" % len(asks), " ".join(sorted(asks - have))[:1500])
        print("  its libraries that the first lacks:", [k for k in need if k not in kexts[0]])
        print("  who else in the first needs it:", sum(w in (x["info"].get("OSBundleLibraries") or {}) for x in kexts[0].values()))
