#!/usr/bin/env python3
"""half11.py TAKER GIVER[:metal]...: could macOS TAKER (a build) use the graphics driver for VMs of the build GIVER, going by names: what each release has of it, which names the GIVER's Metal bundle, its MetalSerializer and its kernel driver
ask for that the TAKER's libraries and kernel lack, and which classes of the kernel's families differ. Names, numbers and sizes only."""
import plistlib, re, struct, sys
builds, sys.argv = sys.argv[1:], [sys.argv[0], sys.argv[1]]
import near11
from kexts import arm64e, drivers
from look import volume

lib11 = {"__name__": "lib11"}
exec(open("lib11.py").read().split("\n_, im, v = volume")[0], lib11)
Held, Library = lib11["Held"], lib11["Library"]

KEXT, CACHE = "com.apple.driver.AppleParavirtGPUIOGPUFamily", "/System/Library/dyld/dyld_shared_cache_arm64e"
E, FAMILIES = "/System/Library/Extensions/", ["com.apple.iokit.IOGPUFamily", "com.apple.iokit.IOMobileGraphicsFamily", "com.apple.iokit.IOSurface"]


def symbols(b):
    """{defined name: kind}, [(undefined name, library)], [libraries] of a program."""
    have, want, libs, p, table = {}, [], [], 32, None
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c == 2:
            table = struct.unpack_from("<4I", b, p + 8)
        if c & 0x7FFFFFFF in (0xC, 0x18, 0x1F):
            at = p + struct.unpack_from("<I", b, p + 8)[0]
            libs.append(b[at:b.index(b"\0", at)].decode())
        p += s
    for i in range(table[1]):
        x, kind, _, desc, value = struct.unpack_from("<IBBHQ", b, table[0] + 16 * i)
        name = b[table[2] + x:b.index(b"\0", table[2] + x)].decode()
        if kind & 0xE == 0xE and not kind & 0xE0:
            have[name] = kind
        elif not kind & 0xEE and kind & 1:
            want.append((name, libs[(desc >> 8) - 1] if 0 < desc >> 8 <= len(libs) else "?"))
    return have, want, libs


def section(b, name):
    p = 32
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c == 0x19:
            for i in range(struct.unpack_from("<I", b, p + 64)[0]):
                q = p + 72 + 80 * i
                if b[q:q + 16].rstrip(b"\0") == name.encode():
                    size, at = struct.unpack_from("<QI", b, q + 40)
                    return b[at:at + size]
        p += s
    return b""


class Release:
    def __init__(self, build):
        self.build, (_, _, self.v) = build, volume(build)
        self.kexts, self.libs, self.words = drivers(self.v), {}, {}
        self.cache = Held(self.v, CACHE)
        at, n = struct.unpack("<2I", self.cache.read(24, 8))
        self.paths = [self.cache.text(struct.unpack("<3Q2I", self.cache.read(at + 32 * i, 32))[3]) for i in range(n)]

    def lib(self, path):
        if path not in self.libs:
            tail = path.split("/System/Library/")[-1].split("/usr/lib/")[-1]
            self.libs[path] = Library(self.cache, tail) if any(p.endswith("/" + tail) for p in self.paths) else None
        return self.libs[path]

    def names(self, path):
        l = self.lib(path)
        return set(l.names.values()) if l else None

    def methods(self, path):
        l, out = self.lib(path), set()
        for va, size, name in l.sections if l else []:
            if name.endswith("__objc_methname"):
                out |= set(self.cache.read(l.place(va), size).split(b"\0"))
        return out

    def driver(self, k):
        path, near11.v = self.kexts[k]["exe"], self.v
        return near11.Driver(path[len(E):])


def size(d, cls):
    for a, n in d.names.items():
        if re.fullmatch("__ZN%d%s9MetaClassC[12]Ev" % (len(cls), cls), n):
            for q in range(a, a + 96, 4):
                x = d.code(q)
                if x and x.op_str.startswith("w3, #") and x.mnemonic in ("mov", "movz"):
                    return int(x.op_str[5:].split(",")[0], 0)


def slots(d, cls):
    at, n = next((a for a, m in d.names.items() if m == "__ZTV%d%s" % (len(cls), cls)), None), 0
    while at and (d.held(at + 16 + 8 * n) or any(d.b[d.at(at + 16 + 8 * n):][:8])):
        n += 1
    return n


def say(what, names, limit=60):
    names = sorted(names)
    print("  %s: %d" % (what, len(names)), " ".join(names[:limit]), "..." if len(names) > limit else "")


def kernel_half(r):
    d = r.driver(KEXT)
    kinds = sorted({m for n in d.names.values() for m in re.findall(r"^__ZTV\d+(\w+)$", n)})
    print("  kernel driver's classes", [(k, size(d, k), slots(d, k)) for k in kinds])
    if KEXT in taker.kexts:
        t = taker.driver(KEXT)
        print("  the taker's            ", [(k, size(t, k), slots(t, k)) for k in sorted({m for n in t.names.values() for m in re.findall(r"^__ZTV\d+(\w+)$", n)})])
        length = lambda q: {q.names[a]: (q.places[i + 1] if i + 1 < len(q.places) else a) - a for i, a in enumerate(q.places)}
        a, g = length(t), length(d)
        say("functions only in the giver's", g.keys() - a.keys()), say("functions only in the taker's", a.keys() - g.keys())
        say("functions of another length", {"%s:%#x>%#x" % (n, a[n], g[n]) for n in a.keys() & g.keys() if a[n] != g[n] and "GLOBAL" not in n}, 90)
    asks = set(d.imports) | set(d.bound.values())
    kernel = set()
    for n in taker.v.dir(taker.v.find("/System/Library/Kernels")[0]):
        if re.fullmatch(r"kernel\.release\.\w+", n):
            kernel |= set(symbols(arm64e(taker.v.open("/System/Library/Kernels/" + n)))[0])
    for k in taker.kexts:
        if k in FAMILIES or k in (r.kexts[KEXT]["info"].get("OSBundleLibraries") or {}):
            if taker.kexts[k]["exe"]:
                kernel |= set(symbols(arm64e(taker.v.open(taker.kexts[k]["exe"])))[0])
    say("the kernel driver asks for %d names; not in the taker's kernel or families" % len(asks), asks - kernel)
    for k in FAMILIES:
        t, g = taker.driver(k), r.driver(k)
        differ = []
        for c in sorted({m for n in g.names.values() for m in re.findall(r"^__ZTV\d+(\w+)$", n)}):
            x, y = (size(t, c), slots(t, c)), (size(g, c), slots(g, c))
            if x != y:
                differ.append((c, x, y))
        print("  classes of", k, "with another size or number of functions (taker, giver):", differ)


taker = Release(builds[0])
for r, what in [(taker, "")] + [(Release(b.split(":")[0]), b) for b in builds[1:]]:
    print("##", r.build)
    for k in [KEXT] + FAMILIES:
        x = r.kexts.get(k)
        print("  kernel", k, x and (x["info"].get("CFBundleVersion"), r.v.size(r.v.find(x["exe"])[0])))
    if KEXT in r.kexts:
        print("  asks for", {n: {k: x for k, x in q.items() if k[:2] in ("Me", "IO")} for n, q in r.kexts[KEXT]["info"]["IOKitPersonalities"].items()})
    print("  bundles", [n for n in r.v.dir(r.v.find(E[:-1])[0]) if re.search("aravirt", n)])
    print("  libraries", [p for p in r.paths if re.search(r"MetalSerializer|/IOGPU|ParavirtualizedG|/Metal$|IOMobileFramebuffer", p)])
    if r is taker:
        continue
    if "metal" not in what:
        kernel_half(r)
        continue
    b = arm64e(r.v.open(E + "AppleParavirtGPUMetalIOGPUFamily.bundle/Contents/MacOS/AppleParavirtGPUMetalIOGPUFamily"))
    have, want, libs = symbols(b)
    print("  bundle", len(b), "bytes, needs", libs)
    serial = next(p for p in r.paths if p.endswith("/MetalSerializer"))
    own, system = r.lib(serial), set().union(*(taker.names(p) for p in taker.paths if p.startswith("/usr/lib/system/")))
    for label, needed in (("the Metal bundle", want),):
        for lib in sorted({l for _, l in needed}):
            names = taker.names(lib)
            asked = {n for n, l in needed if l == lib}
            if names is None:
                print("  %s asks %s for %d names: no such library" % (label, lib, len(asked)))
                continue
            source = r.names(lib) or set()
            say("%s asks %s for %d names; gone there (and seen in the giver's)" % (label, lib, len(asked)), {n for n in asked - names if n in source})
            if asked - names - source - system:
                say("  not seen in either", asked - names - source - system, 12)
    print("  MetalSerializer needs", len(own.sections), "sections,", sum(s for _, s, _ in own.sections), "bytes")
    near = ["/System/Library/Frameworks/Metal.framework/Versions/A/Metal", "/System/Library/PrivateFrameworks/IOGPU.framework/Versions/A/IOGPU"]
    print("  in the taker: MetalSerializer", taker.names(serial) and len(taker.names(serial)), "names; in the giver", len(r.names(serial)))
    if taker.names(serial):
        for n, (t, g) in {x.split("/")[-1]: (taker.names(x), r.names(x)) for x in [serial] + near}.items():
            say(n + ": names only in the giver's", g - t, 40), say(n + ": names only in the taker's", t - g, 25)
    known = set().union(*(taker.methods(p) for p in near + [serial, "/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation", "/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation", "/usr/lib/libobjc.A.dylib"]))
    mine = {s for s in section(b, "__objc_methname").split(b"\0") if s}
    also = set().union(*(r.methods(p) for p in near + [serial]))
    say("method names that the bundle holds, the giver's Metal, IOGPU or MetalSerializer too, the taker's not", {s.decode() for s in (mine & also) - known}, 60)
    kernel_half(r)
