#!/usr/bin/env python3
"""gfx11.py TAKER GIVER LIST OUT [DRIVER...]: joins the A12Z's kernel of the build TAKER with its own drivers of LIST and with the graphics drivers for VMs of the build GIVER, which take the place of the TAKER's of the same name.
Says what they need, what isn't there, and which classes of the TAKER's they were built against in another shape. GIVER may be a folder that update11.py filled. Runs in the folder compat/virtualmac1. Names, numbers and sizes only."""
import re, sys
taker, giver, listed, out = sys.argv[1:5]
more, sys.argv = sys.argv[5:], [sys.argv[0], taker]
import join11f, kexts, near11, same
from kexts import arm64e, drivers
from look import volume
E = "/System/Library/Extensions/"
BORROWED = [n for n in more if n[0] != "+"] or ["com.apple.iokit.IOGPUFamily", "com.apple.iokit.IOMobileGraphicsFamily", "com.apple.iokit.AppleParavirtIOSurface", "com.apple.driver.AppleParavirtGPUIOGPUFamily"]


class Both:
    def __init__(self, own, other):
        self.own, self.other = own, other

    def open(self, path):
        return self.other.open(path[1:]) if path[0] == "@" else self.own.open(path)


def file(v, path):
    return (join11f.File if isinstance(v, join11f.Folder) else apfs_file)(v, path)


apfs_file, kexts.File = kexts.File, file


def opened_at(where):
    if "/" not in where:
        return volume(where)[2]
    return join11f.Folder(where)


own, other = opened_at(taker), opened_at(giver)
have, theirs = drivers(own), drivers(other)
names = [l.split()[0] for l in open(listed) if l[0] != "-"]
names = [n for n in names if n in have]
print("not in", taker, [l.split()[0] for l in open(listed) if l.split()[0] not in have])
todo = list(BORROWED)
while todo:
    n = todo.pop(0)
    d = theirs[n]
    print("##", n, d["info"].get("CFBundleVersion"), "in place of", n in have and have[n]["info"].get("CFBundleVersion"), "used by", [x for x in names if n in have.get(x, {"info": {}})["info"].get("OSBundleLibraries", {})])
    for w, asked in d["info"].get("OSBundleLibraries", {}).items():
        h = have.get(w)
        print("  needs", w, asked, "has", h and (h["info"].get("CFBundleVersion"), h["info"].get("OSBundleCompatibleVersion")), "" if w in names or w in BORROWED else "ADDED")
        if w not in names and w not in BORROWED + todo:
            names.append(w) if h else todo.append(w)
    print("  matches", {k: {a: b for a, b in p.items() if a[:2] in ("IO", "Me")} for k, p in d["info"].get("IOKitPersonalities", {}).items()})
for n in BORROWED:
    have[n] = dict(theirs[n], exe="@" + theirs[n]["exe"])
    if n not in names:
        names.append(n)
same.LOOSE = set(same.LOOSE) | set(BORROWED)


def driver(v, d):
    near11.v = v
    return near11.Driver(d["exe"].lstrip("@")[len(E):])


def size(d, cls):
    for a, n in d.names.items():
        if re.fullmatch("__ZN%d%s9MetaClassC[12]Ev" % (len(cls), cls), n):
            for q in range(a, a + 96, 4):
                x = d.code(q)
                if x and x.op_str.startswith("w3, #") and x.mnemonic in ("mov", "movz"):
                    return int(x.op_str[5:].split(",")[0], 0)


def slots(d, cls):
    at, r = next((a for a, m in d.names.items() if m == "__ZTV%d%s" % (len(cls), cls)), None), []
    while at and (d.held(at + 16 + 8 * len(r)) or any(d.b[d.at(at + 16 + 8 * len(r)):][:8])):
        r.append(d.held(at + 16 + 8 * len(r)))
    return r


opened, asks = [driver(other, theirs[n]) for n in BORROWED], {}
made = {c for d in opened for n in d.names.values() for c in re.findall(r"^__ZTV\d+(\w+)$", n)}
offered = set()
for d in opened:
    offered |= set(d.names.values())
for n, d in zip(BORROWED, opened):
    for x in set(d.imports) | set(d.bound.values()):
        if x not in offered:
            asks.setdefault(x, []).append(n.split(".")[-1])
outside = sorted({c for x in asks for c in re.findall(r"^__Z(?:TV|N)\d+?([A-Z]\w+?)(?:9MetaClass|10gMetaClassE)?E?$", x)})
for w in names:
    if have[w]["exe"] and w not in BORROWED and w in theirs and any(w in theirs[b]["info"].get("OSBundleLibraries", {}) for b in BORROWED):
        a, b = driver(own, have[w]), driver(other, theirs[w])
        for c in sorted({c for n in b.names.values() for c in re.findall(r"^__ZTV\d+(\w+)$", n)}):
            x, y = slots(a, c), slots(b, c)
            if size(a, c) != size(b, c) or x != y:
                print("SHAPE", w, c, "size", size(a, c), size(b, c), "functions", len(x), len(y), "other in slot", [(i, p, q) for i, (p, q) in enumerate(zip(x, y)) if p != q][:6],
                      "asked for by the borrowed:", sorted(x for x in asks if "%d%s" % (len(c), c) in x)[:12])
k = next(n for n in ("kernel.release.vmapple", "kernel.release.t8020") if n in own.dir(own.find("/System/Library/Kernels")[0]))
b = same.join(Both(own, other), k, names, have)
open(out, "wb").write(b)
words = bytes.fromhex("090080921f2500a91f0900f9c0035fd6")
print("our stand-in for a function that isn't there:", b.count(words), "at", hex(b.find(words)))
print("joined", len(names), "drivers,", len(b) >> 20, "MB")
