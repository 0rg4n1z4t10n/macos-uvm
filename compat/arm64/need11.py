#!/usr/bin/env python3
"""need11.py BUILD [BUNDLE-BUILD]: which libraries drawing with the graphics card needs in BUILD that recovery's library cache lacks: all that 11.4's Metal bundle and the compiler plug-in name, and all that those name, and the ones that
they or the compiler hold as a path in their text and may load while they run. Paths and sizes only."""
import json, re, struct, sys
from kexts import arm64e
from base11 import recovery
from look import volume
lib11 = {"__name__": "lib11"}
exec(open("lib11.py").read().split("\n_, im, v = volume")[0], lib11)
CACHE, E = "/System/Library/dyld/dyld_shared_cache_arm64e", "/System/Library/Extensions/"
build, giver = sys.argv[1], (sys.argv[2:] or ["20F71"])[0]
e, im, full = volume(build)


class Cache:
    def __init__(self, v):
        self.v, self.c = v, lib11["Held"](v, CACHE)
        self.size = self.c.f.size
        at, n = struct.unpack("<2I", self.c.read(16, 8))
        self.maps = [struct.unpack("<3Q2I", self.c.read(at + 32 * i, 32)) for i in range(n)]
        at, n = struct.unpack("<2I", self.c.read(24, 8))
        self.at = {self.c.text(p): va for va, _, _, p, _ in (struct.unpack("<3Q2I", self.c.read(at + 32 * i, 32)) for i in range(n))}

    def place(self, va):
        return next(o + va - a for a, s, o, _, _ in self.maps if a <= va < a + s)

    def head(self, path):
        """[(segment, address, size)], [libraries it names]"""
        p = self.place(self.at[path])
        return commands(self.c.read(p, 32768))


def commands(b):
    q, segs, libs = 32, [], []
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, q)
        if c == 0x19:
            name, va, size, off, _ = struct.unpack_from("<16s4Q", b, q + 8)
            segs.append((name.rstrip(b"\0").decode(), va, size, off))
        if c & 0x7FFFFFFF in (0xC, 0x18, 0x1F, 0x23) or c == 0x80000018:
            r = q + struct.unpack_from("<I", b, q + 8)[0]
            libs.append(b[r:b.index(b"\0", r)].decode())
        q += s
    return segs, libs


def there(v, path):
    try:
        return v.find(path)
    except FileNotFoundError:
        return None


whole = Cache(full)
base = recovery(im)
less = Cache(base)
print("##", e["version"], build, "full cache %.0f MB, %d libraries; recovery's %.0f MB, %d libraries, of which not in the full one: %s" % (whole.size / 1e6, len(whole.at), less.size / 1e6, len(less.at), [p for p in less.at if p not in whole.at][:5]))
short = lambda p: p.replace("/System/Library/", "").replace("PrivateFrameworks/", "P/").replace("Frameworks/", "F/")
plug = E + "AppleParavirtGPUMetal.bundle/Contents/Resources/libAppleParavirtCompilerPlugin.dylib"
bundle = arm64e(volume(giver)[2].open(E + "AppleParavirtGPUMetalIOGPUFamily.bundle/Contents/MacOS/AppleParavirtGPUMetalIOGPUFamily"))
todo, why, texts = [(l, "bundle") for l in commands(bundle)[1]] + [(plug, "bundle, by name")], {}, {}
known = {p: p for p in whole.at}
for p in whole.at:
    known.setdefault(re.sub(r"/Versions/[^/]+/", "/", p), p)


def paths(blob):
    return {known[t] for t in re.findall(r"/(?:System/Library|usr/lib)/[ -~]+", blob.decode("latin1")) for t in [t.split("\0")[0]] if t in known}


for t in paths(bundle):
    todo.append((t, "bundle, by name"))
while todo:
    l, by = todo.pop(0)
    l = known.get(l, l)
    if l in why:
        continue
    why[l] = by
    if l not in whole.at:
        print("  not in the full cache:", l, "by", short(by), "on the disk" if there(full, l) else "")
        continue
    segs, libs = whole.head(l)
    if l not in less.at:
        todo += [(x, l) for x in libs]
missing = [l for l in why if l in whole.at and l not in less.at]
MORE = re.compile("MTLCompiler|Metal|GPUCompiler|IOGPU|IOAccel|CompilerPlugin")
for l in list(missing) + [p for p in whole.at if re.search(r"/(Metal|MTLCompiler)$", p)]:
    segs, _ = whole.head(l)
    for n, va, size, _ in segs:
        if n == "__TEXT":
            for t in paths(whole.c.read(whole.place(va), size)):
                if t not in less.at:
                    texts.setdefault(t, set()).add(l)
total = 0
for l in sorted(missing):
    segs, libs = whole.head(l)
    own = {n: s for n, va, s, _ in segs if n != "__LINKEDIT"}
    total += sum(own.values())
    print("  LACKS %7.0f KB %s, for %s" % (sum(own.values()) / 1e3, l, short(why[l])))
print("  together %.1f MB" % (total / 1e6))
names_of, sizes = {}, {}
for p in whole.at:
    segs, libs = whole.head(p)
    names_of[p], sizes[p] = [known[x] for x in libs if x in known], sum(s for n, _, s, _ in segs if n != "__LINKEDIT")


def closed(first):
    todo, got = list(first), set()
    while todo:
        x = todo.pop()
        if x not in got:
            got.add(x)
            todo += names_of[x]
    return got


in_base = [p for p in less.at if p in whole.at]
for what, first in ("recovery's", in_base), ("recovery's and what drawing needs", in_base + missing), ("what drawing needs", missing):
    got = closed(first)
    print("  CLOSED %s: %d libraries, %.0f MB; recovery's alone %d, %.0f MB" % (what, len(got), sum(sizes[x] for x in got) / 1e6, len(in_base), sum(sizes[x] for x in in_base) / 1e6))
print("  all of the full cache's libraries: %.0f MB" % (sum(sizes.values()) / 1e6))
for t, by in sorted(texts.items()):
    if t not in missing:
        print("  as a text: %s in %s" % (short(t), [short(b) for b in sorted(by)][:3]))
print("  compiler's parts: recovery has", [short(p) for p in less.at if MORE.search(p)])
print("  on recovery's disk:", [d for d in base.dir(base.find("/System/Library/Extensions")[0]) if "Metal" in d or "aravirt" in d], "XPC services:", sorted(x for p in ("/System/Library/Frameworks/Metal.framework/Versions/A/XPCServices", "/System/Library/PrivateFrameworks/MTLCompiler.framework/Versions") for x in (base.dir(base.find(p)[0]) if there(base, p) else [])))
