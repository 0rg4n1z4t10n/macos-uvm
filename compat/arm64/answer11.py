#!/usr/bin/env python3
"""answer11.py BUILD GIVER PATTERN: which Objective-C classes of Metal, IOGPU and the VM graphics card's Metal bundle (of the build GIVER) answer methods whose name fits PATTERN, and from where: a fixed number, a field, or other calls. Names and numbers only."""
import re, struct, sys
from collections import Counter
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from kexts import arm64e
from look import volume
from lifted import Cache, commands, lib11

E = "/System/Library/Extensions/"
F = "/System/Library/"
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM); md.detail = False


class Shared:
    """A library inside the cache."""
    def __init__(self, cache, path):
        self.c, self.head = cache, cache.library(path)[1]
        m = cache.maps[1]; self.base = struct.unpack("<3I4xQ", cache.c.read(m[3], 24))[3]
    def at(self, va, n): return self.c.at(va, n)
    def text(self, va): return self.c.text(va)
    def ptr(self, va):
        x, = struct.unpack("<Q", self.at(va, 8))
        return ((x & 0xFFFFFFFF) + self.base if x >> 63 else x & (1 << 43) - 1), None


class Loose:
    """An ordinary file with chained fixups."""
    def __init__(self, b):
        self.head = b; self.b = b; self.segs, self.imports = [], []
        for k, c in commands(b):
            if k == 0x19: self.segs.append(struct.unpack_from("<4Q", c, 24))
            if k == 0x80000034:
                at, n = struct.unpack_from("<2I", c, 8); f = b[at:at + n]; _, _, im, sy, cnt, form, _ = struct.unpack_from("<7I", f); step = {1: 4, 2: 8, 3: 16}[form]
                for i in range(cnt):
                    v, = struct.unpack_from("<Q" if form == 3 else "<I", f, im + step * i); s = sy + (v >> 32 if form == 3 else v >> 9); self.imports.append(f[s:f.index(b"\0", s)].decode())
        self.old = not self.imports
    def off(self, va): return next(va - v + o for v, vs, o, fs in self.segs if v <= va < v + vs)
    def at(self, va, n): o = self.off(va); return self.b[o:o + n]
    def text(self, va): o = self.off(va); return self.b[o:self.b.index(b"\0", o)].decode("latin1")
    def ptr(self, va):
        x, = struct.unpack("<Q", self.at(va, 8))
        if self.old: return x & (1 << 43) - 1, None
        if x >> 62 & 1: i = x & 0xFFFF; return 0, self.imports[i] if i < len(self.imports) else "?"
        return (x & 0xFFFFFFFF if x >> 63 else x & (1 << 43) - 1), None


def sections(head):
    for k, c in commands(head):
        if k == 0x19:
            for i in range(struct.unpack_from("<I", c, 64)[0]):
                s = c[72 + 80 * i:152 + 80 * i]; yield s[:16].rstrip(b"\0").decode(), *struct.unpack_from("<2Q", s, 32)


def methods(x, at):
    if not at: return
    f, n = struct.unpack("<2I", x.at(at, 8))
    for i in range(n):
        if f >> 31:
            p = at + 8 + 12 * i; a, _, c = struct.unpack("<3i", x.at(p, 12)); s = p + a
            yield x.text(s if f & 0x40000000 or isinstance(x, Shared) else x.ptr(s)[0]), p + 8 + c
        else: p = at + 8 + 24 * i; yield x.text(x.ptr(p)[0]), x.ptr(p + 16)[0]


def classes(x):
    for s, va, n in sections(x.head):
        if s != "__objc_classlist": continue
        for i in range(n // 8):
            c = x.ptr(va + 8 * i)[0]; ro = x.ptr(c + 32)[0] & ~7; sup, bound = x.ptr(c + 8)
            above = bound or (x.text(x.ptr((x.ptr(sup + 32)[0] & ~7) + 24)[0]) if sup else None)
            fields = {}; iv = x.ptr(ro + 48)[0]
            if iv:
                for j in range(struct.unpack("<2I", x.at(iv, 8))[1]):
                    p = iv + 8 + 32 * j; o = x.ptr(p)[0]
                    if o: fields[struct.unpack("<I", x.at(o, 4))[0]] = (x.text(x.ptr(p + 8)[0]), x.text(x.ptr(p + 16)[0])[:40], o)
            yield x.text(x.ptr(ro + 24)[0]), above, list(methods(x, x.ptr(ro + 32)[0])), fields


def source(x, va, fields):
    regs, seen = {}, []
    where = {o: (n, at) for at, (n, t, o) in fields.items()}
    for i in md.disasm(x.at(va, 4 * 24), va):
        m, o = i.mnemonic, i.op_str; seen.append(m)
        if m == "adrp": r, v = o.split(", #"); regs[r] = int(v, 16)
        elif m == "add" and (g := re.fullmatch(r"(\w+), (\w+), #(\w+)", o)) and isinstance(regs.get(g[2]), int): regs[g[1]] = regs[g[2]] + int(g[3], 16 if "x" in g[3] else 10)
        elif m in ("ldrsw", "ldr") and (g := re.fullmatch(r"(\w+), \[(\w+)(?:, #(\w+))?\]", o)) and isinstance(regs.get(g[2]), int):
            v = regs[g[2]] + int(g[3] or "0", 0)
            if v in where: regs[g[1]] = regs["x" + g[1][1:]] = ("field", where[v])
        elif m.startswith("ldr") and (g := re.search(r"\[x0, (\w+)", o)) and isinstance(regs.get(g[1], regs.get("x" + g[1][1:])), tuple): return "the field %s at %d%s" % (*regs.get(g[1], regs.get("x" + g[1][1:]))[1], rest(x, i, o))
        elif m.startswith("ldr") and (g := re.search(r"\[x0, #(\w+)\]", o)):
            at = int(g[1], 0); near = max((k for k in fields if k <= at), default=None)
            return "the field %s at %d%s" % (fields[near][0] + (" + %d" % (at - near) if at != near else "") if near is not None else "of a class above", at, rest(x, i, o))
        elif m in ("mov", "movz") and re.fullmatch(r"w0, (#\w+|wzr)", o):
            if next(md.disasm(x.at(i.address + 4, 4), 0)).mnemonic.startswith("ret"): return "always %s" % o[4:].lstrip("#")
        elif m.startswith("ret") or m in ("b", "br", "braa", "brab", "braaz"): break
    return "other: " + " ".join(seen[:14])


def rest(x, i, o):
    out = []
    for j in md.disasm(x.at(i.address + 4, 16), 0):
        if j.mnemonic.startswith("ret"): break
        out.append(j.mnemonic + ("" if j.mnemonic not in ("ubfx", "and", "tbnz", "tbz") else " " + ",".join(re.findall(r"#(\w+)", j.op_str))))
    return (", then " + " ".join(out)) if out else ""


if __name__ == "__main__":
    build, giver, want = sys.argv[1], sys.argv[2], re.compile(sys.argv[3])
    vol = volume(build)[2]; cache = Cache(lib11["Held"](vol, F + "dyld/dyld_shared_cache_arm64e"))
    given = volume(giver)[2] if giver != build else vol
    todo = [("Metal", Shared(cache, F + "Frameworks/Metal.framework/Versions/A/Metal"))]
    todo += [(p.split("/")[-1], Shared(cache, p)) for p in cache.images if re.search(r"/(IOGPU|IOAccelerator|MetalTools)$", p) or "MTLIOAccel" in p]
    name = "AppleParavirtGPUMetalIOGPUFamily"
    todo.append(("bundle of " + giver, Loose(arm64e(given.open(E + name + ".bundle/Contents/MacOS/" + name)))))
    for label, x in todo:
        k = 0
        for n, above, got, fields in classes(x):
            k += 1
            if n.endswith("Device") or n == "_MTLDevice": print("## %s %s: %s < %s, %d methods" % (build, label, n, above, len(got)))
            for m, va in got:
                if want.search(m): print("## %s %s: -[%s %s] gives %s" % (build, label, n, m, source(x, va, fields)))
        print("## %s %s: %d classes read" % (build, label, k), flush=True)
