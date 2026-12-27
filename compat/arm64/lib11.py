#!/usr/bin/env python3
"""lib11.py BUILD LIBRARY PATTERN...: what the functions of a system library say and call, for macOS 11's arm64e library cache. A PATTERN picks functions by their name (@NAME) or by the words they hold. Prints for each function its calls,
the words it uses and the numbers it compares with, in order; names only, no code."""
import bisect, re, struct, sys, time
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from apfs import File
from look import volume

LIMIT = 70


class Held:
    """The file, read piece by piece as it is needed."""
    def __init__(self, vol, path):
        self.f, self.got = File(vol, vol.find(path)[0]), {}

    def read(self, at, n):
        step = 1 << 20
        out = b""
        for i in range(at // step, (at + n - 1) // step + 1):
            if i not in self.got:
                self.got[i] = self.f.read(i * step, min(step, self.f.size - i * step))
            out += self.got[i]
        return out[at % step:at % step + n]

    def text(self, at):
        b = b""
        while b"\0" not in b:
            b += self.read(at + len(b), 256)
        return b[:b.index(b"\0")].decode("latin1")


class Library:
    def __init__(self, c, name):
        at, n = struct.unpack("<2I", c.read(16, 8))
        maps = [struct.unpack("<3Q2I", c.read(at + 32 * i, 32)) for i in range(n)]
        self.place = place = lambda va: next((o + va - a for a, s, o, _, _ in maps if a <= va < a + s), None)
        at, n = struct.unpack("<2I", c.read(24, 8))
        heads = []
        for i in range(n):
            va, _, _, p, _ = struct.unpack("<3Q2I", c.read(at + 32 * i, 32))
            heads.append((va, c.text(p)))
        self.libraries = sorted(heads)
        self.va = next(va for va, p in heads if p.endswith("/" + name))
        self.c, self.names, self.sections = c, {}, []
        p = place(self.va)
        self.commands(p)
        at, size = struct.unpack("<2Q", c.read(0x48, 16))
        no, nn, so, ss, eo, en = struct.unpack("<6I", c.read(at, 24))
        for i in range(en):
            off, first, many = struct.unpack("<3I", c.read(at + eo + 12 * i, 12))
            if off == p:
                self.symbols(at + no + 16 * first, many, at + so)
        self.starts = sorted(self.names)

    def commands(self, p):
        q = p + 32
        for _ in range(struct.unpack("<I", self.c.read(p + 16, 4))[0]):
            k, s = struct.unpack("<2I", self.c.read(q, 8))
            b = self.c.read(q, s)
            if k == 0x19:
                for i in range(struct.unpack_from("<I", b, 64)[0]):
                    sect, seg, va, size = struct.unpack_from("<16s16s2Q", b, 72 + 80 * i)
                    self.sections.append((va, size, seg.rstrip(b"\0").decode() + "," + sect.rstrip(b"\0").decode()))
            if k == 2:
                self.symbols(*struct.unpack_from("<3I", b, 8))
            q += s

    def symbols(self, at, n, strings):
        b = self.c.read(at, 16 * n) if n else b""
        for i in range(n):
            x, t, _, _, va = struct.unpack_from("<IBBHQ", b, 16 * i)
            if va and t & 0xE == 0xE:
                self.names[va] = self.c.text(strings + x)

    def section(self, name):
        va, size = next((a, s) for a, s, n in self.sections if n == name)
        return va, self.c.read(self.place(va), size)


def signed(v, bits):
    return v - (1 << bits) if v >> (bits - 1) & 1 else v


_, im, v = volume(sys.argv[1])
c = Held(v, "/System/Library/dyld/dyld_shared_cache_arm64e")
l = Library(c, sys.argv[2])
base, code = l.section("__TEXT,__text")
words = struct.unpack("<%dI" % (len(code) // 4), code)
said = {}
for a, s, n in l.sections:
    if n in ("__TEXT,__cstring", "__TEXT,__oslogstring", "__TEXT,__objc_methname"):
        b, at = l.section(n)[1], 0
        for t in b.split(b"\0"):
            if t:
                said[a + at] = t.decode("latin1")
            at += len(t) + 1
for a, s, n in l.sections:
    if n.endswith("__cfstring"):
        b = l.section(n)[1]
        for i in range(0, s, 32):
            to = struct.unpack_from("<Q", b, i + 16)[0] & 0x7FFFFFFFF
            hit = next((said[x] for x in (to, to + 0x180000000) if x in said), None)
            if hit:
                said[a + i] = "@" + hit
starts = [x for x in l.starts if base <= x < base + len(code)]
print("##", sys.argv[1], sys.argv[2], len(starts), "functions", len(said), "words", "read %d MB" % (im.read >> 20))
uses, targets = {}, {}
for i, w in enumerate(words):
    if w & 0x9F000000 == 0x90000000:
        reg, page = w & 31, (base + 4 * i & ~0xFFF) + (signed((w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3, 21) << 12)
        for j in range(i + 1, min(i + 9, len(words))):
            u = words[j]
            if u >> 5 & 31 == reg and u & 0xFFC00000 == 0x91000000:
                uses[base + 4 * j] = page + (u >> 10 & 0xFFF)
                break
            if u >> 5 & 31 == reg and u & 0xFFC00000 == 0xF9400000:
                uses[base + 4 * j] = page + (u >> 10 & 0xFFF) * 8
                break
            if u & 31 == reg and u & 0x9F000000 == 0x90000000:
                break
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)


others = {}


def owner(va):
    i = bisect.bisect_right(starts, va) - 1
    return starts[i] if i >= 0 else None


def name(va):
    if va in l.names:
        return l.names[va]
    if va in said:
        return '"%s"' % said[va][:90]
    b = c.read(l.place(va), 12) if l.place(va) and not base <= va < base + len(code) else b""
    if len(b) == 12:
        x, y, z = struct.unpack("<3I", b)
        if x & 0x9F000000 == 0x90000000:
            page = (va & ~0xFFF) + (signed((x >> 5 & 0x7FFFF) << 2 | x >> 29 & 3, 21) << 12)
            to = page + (y >> 10 & 0xFFF) * (8 if y & 0xFFC00000 == 0xF9400000 else 1)
            v, = struct.unpack("<Q", c.read(l.place(to), 8))
            to = 0x180000000 + (v & 0xFFFFFFFF) if v >> 63 else v & 0x7FFFFFFFFFF
            va, path = l.libraries[bisect.bisect_right(l.libraries, (to, "~")) - 1]
            if path not in others:
                others[path] = Library(c, path.rsplit("/", 1)[-1]).names
            return others[path].get(to, "in " + path.rsplit("/", 1)[-1] + " %#x" % (to - va))
    near = owner(va) if base <= va < base + len(code) else None
    return "%s+%#x" % (l.names[near], va - near) if near else "%#x" % va


def tell(at):
    i = bisect.bisect_right(starts, at)
    end = starts[i] if i < len(starts) else base + len(code)
    print("--", l.names[at], end - at)
    shown = 0
    for x in md.disasm(code[at - base:end - base], at):
        line = None
        if x.mnemonic in ("bl", "b") and not at <= int(x.op_str[1:], 16) < end:
            line = x.mnemonic + " " + name(int(x.op_str[1:], 16))
        elif x.address in uses:
            line = "uses " + name(uses[x.address])
        elif x.mnemonic in ("cmp", "tbz", "tbnz", "cbz", "cbnz", "ccmp") or x.mnemonic.startswith("b.") or x.mnemonic == "b":
            line = x.mnemonic + " " + re.sub(r"#0x([0-9a-f]{6,})", lambda m: "+%#x" % (int(m[1], 16) - at), x.op_str)
        elif x.mnemonic in ("mrs", "msr", "svc", "brk", "udf") or x.mnemonic[:3] == "blr" or x.op_str.startswith("s3_"):
            line = x.mnemonic + " " + x.op_str
        elif x.mnemonic in ("mov", "movz", "orr", "movk") and re.match(r"[wx][0-7], ", x.op_str):
            line = x.mnemonic + " " + x.op_str
        if line:
            shown += 1
            if shown <= LIMIT:
                print("   +%#x %s" % (x.address - at, line))
    if shown > LIMIT:
        print("   and", shown - LIMIT, "more")


done = set()
for p in sys.argv[3:]:
    if p.startswith("="):
        LIMIT = int(p[1:])
        continue
    if p.startswith(">"):
        away = {}
        for i, w in enumerate(words):
            if w >> 26 in (0x25, 5):
                to = base + 4 * i + (signed(w & 0x3FFFFFF, 26) << 2)
                if not base <= to < base + len(code) and l.place(to) is not None:
                    away.setdefault(to, set()).add(owner(base + 4 * i))
        for to, who in away.items():
            if re.search(p[1:], name(to)):
                print("calls of", name(to), sorted(l.names[x] for x in who if x))
        continue
    if p.startswith("?"):
        print("names", p, [l.names[x] for x in starts if re.search(p[1:], l.names[x])][:LIMIT])
        continue
    if p.startswith("~"):
        wanted = {x for x in l.names if re.search(p[1:], l.names[x])}
        near = lambda to: any(x in wanted for x in (to, to - 16))
        found = sorted({owner(u) for u, to in uses.items() if near(to) and owner(u)})
        print("users of", p[1:], len(wanted), [l.names[x] for x in found])
    elif p.startswith("<"):
        wanted = {x for x in l.names if re.search(p[1:], l.names[x])}
        print("callers of", p[1:], sorted({l.names[owner(base + 4 * i)] for i, w in enumerate(words) if w >> 26 in (0x25, 5) and owner(base + 4 * i) and base + 4 * i + (signed(w & 0x3FFFFFF, 26) << 2) in wanted}))
        continue
    if p.startswith("~"):
        pass
    elif p.startswith("@"):
        found = [x for x in starts if re.search(p[1:], l.names[x])]
    else:
        hits = {a for a, t in said.items() if re.search(p, t)}
        found = sorted({owner(u) for u, to in uses.items() if to in hits and owner(u)})
        print("words", p, len(hits), [l.names[x] for x in found][:12])
    for x in found[:6]:
        if x not in done:
            done.add(x)
            tell(x)
print("read", im.read >> 20, "MB")
