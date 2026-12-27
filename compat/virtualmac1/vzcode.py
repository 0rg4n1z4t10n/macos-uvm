#!/usr/bin/env python3
"""vzcode.py BUILD helper|framework x86_64|arm64 WORD...: which functions of Virtualization.framework use a text with WORD in it, what other texts those functions use, and who calls them."""
import bisect, collections, re, struct, sys

from capstone import CS_ARCH_ARM64, CS_ARCH_X86, CS_MODE_64, CS_MODE_ARM, Cs

from apfs import Cache, File
from intel import HELPER, halves
from look import cryptex, volume

FOLDER = "/System/Library/dyld"


class Program:
    """Segments and functions of a program, from its file or from the shared cache."""
    def __init__(self, read, head_at, arch):
        self.read, self.arch, self.names, self.parts = read, arch, {}, []
        h = read(head_at, 32)
        c, p, starts, self.lines = read(head_at + 32, struct.unpack_from("<I", h, 20)[0]), 0, None, []
        for _ in range(struct.unpack_from("<I", h, 16)[0]):
            cmd, s = struct.unpack_from("<2I", c, p)
            if cmd == 0x19:
                a, n, f, fn = struct.unpack_from("<4Q", c, p + 24)
                name = c[p + 8:p + 24].rstrip(b"\0").decode()
                self.parts.append((name, a, n, f, fn))
                for i in range(struct.unpack_from("<I", c, p + 64)[0]):
                    q = p + 72 + 80 * i
                    self.lines.append((c[q:q + 16].rstrip(b"\0").decode(), *struct.unpack_from("<2Q", c, q + 32)))
            elif cmd == 0x26:
                starts = struct.unpack_from("<2I", c, p + 8)
            p += s
        self.base = next(x for x in self.parts if x[0] == "__TEXT")[1]
        self.starts = starts

    def functions(self, raw):
        out, a, p = [], self.base, 0
        while p < len(raw) and raw[p]:
            v = s = 0
            while True:
                v |= (raw[p] & 127) << s
                s, p = s + 7, p + 1
                if not raw[p - 1] & 128:
                    break
            a += v
            out.append(a)
        return out


def from_file(b, arch):
    segs = []

    def read(at, n):
        for a, s, f in segs:
            if a <= at < a + s:
                return b[f + at - a:f + at - a + n]
        raise ValueError(hex(at))
    o = 32
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, o)
        if c == 0x19:
            a, _, f, fn = struct.unpack_from("<4Q", b, o + 24)
            segs.append((a, fn, f))
        o += s
    p = Program(read, next(a for a, s, f in segs if f == 0 and s), arch)
    p.list = p.functions(b[p.starts[0]:sum(p.starts)])
    p.pointer = lambda v: v & 0xFFFFFFFFF if arch == "arm64" else v & 0xFFFFFFFFF
    return p


def from_cache(v, arch):
    path = FOLDER + "/dyld_shared_cache_" + arch
    c = Cache(v, path)
    at = c.images[next(x for x in c.images if x.endswith("/Virtualization"))]
    p = Program(c.read, at, arch)
    link = next(x for x in p.parts if x[0] == "__LINKEDIT")
    p.list = p.functions(c.read(link[1] + p.starts[0] - link[3], p.starts[1]))
    base = min(m[0] for _, _, maps, _ in c.files for m in maps)
    if arch.startswith("x86"):
        p.pointer = lambda x: (x & 0xFFFFFFFFFF) + base
    elif arch == "arm64e" and struct.unpack_from("<I", c.read(base, 0x1D0), 0x1C0)[0] and v.sealed:
        p.pointer = lambda x: (x & 0x3FFFFFFFF) + base
    else:
        p.pointer = lambda x: (x & 0xFFFFFFFF) + (base & ~0xFFFFFFFF)
    d = v.dir(v.find(FOLDER)[0])
    name = path.rsplit("/", 1)[1]
    f = File(v, d[name + ".symbols" if name + ".symbols" in d else name][0])
    off, size = struct.unpack_from("<2Q", f.read(0, 0x60), 0x48)
    print("local names", hex(off), hex(size), "files", [n for n in d if n.startswith(name)][:12])
    if size:
        no, nc, so, ss, eo, ec = struct.unpack_from("<6I", f.read(off, 24))
        wide = name + ".symbols" in d
        e = f.read(off + eo, ec * (16 if wide else 12))
        for dylib, first, count in struct.iter_unpack("<Q2I" if wide else "<3I", e):
            if dylib in (at - base, at):
                n = f.read(off + no + 16 * first, 16 * count)
                t = [struct.unpack_from("<IBBHQ", n, 16 * i) for i in range(count)]
                low, high = min(x[0] for x in t), max(x[0] for x in t) + 4096
                s = f.read(off + so + low, min(high, ss) - low)
                p.names = {x[4]: s[x[0] - low:s.index(b"\0", x[0] - low)].decode() for x in t}
    methods(p)
    return p


def methods(p):
    """Names of functions, from the lists that Objective-C keeps of its classes."""
    q8 = lambda a: struct.unpack("<Q", p.read(a, 8))[0]
    ptr = lambda a: p.pointer(q8(a)) if q8(a) else 0
    text = lambda a: p.read(a, 300).split(b"\0")[0].decode("ascii")

    offsets, words_at = [], None

    def lists(at, owner, sign):
        if not at:
            return
        size, n = struct.unpack("<2I", p.read(at, 8))
        if n > 2000:
            return
        small, size = size >> 31, size & 0xFFFC
        for i in range(n):
            m = at + 8 + i * size
            try:
                if small:
                    a, _, c = struct.unpack("<3i", p.read(m, 12))
                    if words_at is None:
                        offsets.append(a)
                        continue
                    name = text(words_at + a) if words_at else text(ptr(m + a))
                    code = m + 8 + c
                else:
                    name, code = text(ptr(m)), ptr(m + 16)
                p.names[code] = f"{sign}[{owner} {name}]"
            except (ValueError, UnicodeDecodeError):
                pass

    p.classes, bad = {}, []

    def walk():
        for section, at, size in p.lines:
            if section in ("__objc_classlist", "__objc_catlist"):
                for i in range(0, size, 8):
                    try:
                        c = ptr(at + i)
                        if section == "__objc_catlist":
                            name = text(ptr(c))
                            lists(ptr(c + 16), name, "-"), lists(ptr(c + 24), name, "+")
                            continue
                        ro = ptr(c + 32) & ~7
                        name = text(ptr(ro + 24))
                        p.classes[c] = name
                        lists(ptr(ro + 32), name, "-")
                        lists(ptr((ptr(ptr(c) + 32) & ~7) + 32), name, "+")
                    except (ValueError, UnicodeDecodeError) as e:
                        bad.append((section, hex(at + i), hex(q8(at + i)), hex(c), repr(e)[:80]))

    walk()
    if offsets:
        known = set()
        for section, at, size in p.lines:
            if section == "__objc_selrefs":
                known = {p.pointer(x) for x, in struct.iter_unpack("<Q", p.read(at, size))}
        best = collections.Counter(t - a for a in set(offsets) for t in known).most_common(2)
        print("names of methods count from", [(hex(x), n) for x, n in best], "of", len(set(offsets)))
        words_at = best[0][0] if best and best[0][1] > 20 else 0
        bad.clear()
        walk()
    if bad:
        print("not read", len(bad), bad[:3])


def study(p, words, show=60):
    texts, sel = {}, {}
    for n, a, s in p.lines:
        if n in ("__cstring", "__objc_methname", "__oslogstring", "__const", "__objc_classname") and s:
            b = p.read(a, s)
            for m in re.finditer(rb"[ -~\n]{4,}", b):
                texts[a + m.start()] = m.group().decode()
        if n in ("__objc_selrefs", "__cfstring", "__objc_classrefs"):
            b = p.read(a, s)
            step = 32 if n == "__cfstring" else 8
            for i in range(0, s - 7, step):
                q = p.pointer(struct.unpack_from("<Q", b, i + (16 if step == 32 else 0))[0])
                try:
                    t = p.read(q, 200).split(b"\0")[0]
                    if n != "__objc_classrefs" and t.isascii():
                        sel[a + i] = ("@" if n == "__objc_selrefs" else "") + t.decode()
                except ValueError:
                    pass
    texts.update(sel)
    keys = sorted(texts)

    def text(at):
        i = bisect.bisect_right(keys, at) - 1
        return texts[keys[i]] if i >= 0 and at - keys[i] < max(8, len(texts[keys[i]])) else None
    code = next((a, s) for n, a, s in p.lines if n == "__text")
    b = p.read(*code)
    uses, calls = collections.defaultdict(list), collections.defaultdict(set)
    where = lambda a: p.list[bisect.bisect_right(p.list, a) - 1]
    if p.arch.startswith("x86"):
        for m in re.finditer(rb"(?s)[\x48\x4c][\x8d\x8b][\x05\x0d\x15\x1d\x25\x2d\x35\x3d]|\x0f[\x10\x28][\x05\x0d\x15\x1d\x25\x2d\x35\x3d]", b):
            at = m.start()
            if at + 7 <= len(b):
                t = text(code[0] + at + 7 + struct.unpack_from("<i", b, at + 3)[0])
                if t:
                    uses[where(code[0] + at)].append(t)
        for m in re.finditer(rb"(?s)[\xe8\xe9]", b):
            at = m.start()
            if at + 5 <= len(b):
                to = code[0] + at + 5 + struct.unpack_from("<i", b, at + 1)[0]
                if code[0] <= to < code[0] + code[1]:
                    calls[to].add(where(code[0] + at))
    else:
        w = struct.unpack("<%dI" % (len(b) // 4), b[:len(b) & ~3])
        page = {}
        for i, x in enumerate(w):
            a = code[0] + 4 * i
            if x & 0x9F000000 == 0x90000000:
                imm = (x >> 5 & 0x7FFFF) << 2 | x >> 29 & 3
                page[x & 31] = (a & ~0xFFF) + ((imm - ((imm >> 20) << 21)) << 12)
            elif x & 0xFFC00000 in (0x91000000, 0xF9400000) and (x >> 5 & 31) in page:
                t = text(page[x >> 5 & 31] + (x >> 10 & 0xFFF) * (8 if x >> 24 == 0xF9 else 1))
                if t:
                    uses[where(a)].append(t)
            elif x & 0x7C000000 == 0x14000000:
                imm = x & 0x3FFFFFF
                calls[a + 4 * (imm - ((imm >> 25) << 26))].add(where(a))
    name = lambda a: p.names.get(a, "") + " " + hex(a)
    while words and words[0].startswith(("calls:", "users:")):  # what stands before each call of one function, or of the one with a text
        w, words = words[0][6:], words[1:]
        want = int(w, 16) if w.startswith("0x") else next(f for f, ts in uses.items() if any(re.search(w, t) for t in ts))
        print("######", w, hex(want))
        md = Cs(CS_ARCH_X86, CS_MODE_64) if p.arch.startswith("x86") else Cs(CS_ARCH_ARM64, CS_MODE_ARM)
        for f in sorted(calls.get(want, ())):
            i = bisect.bisect_right(p.list, f) - 1
            print("####", name(f), "called by", [name(x) for x in sorted(calls.get(f, ()))][:6], "texts", [t[:60] for t in uses.get(f, [])][:12])
            last, seen = [], []
            for q in md.disasm(p.read(f, (p.list[i + 1] if i + 1 < len(p.list) else code[0] + code[1]) - f), f):
                m = re.search(r"\[rip ([+-]) (0x[0-9a-f]+)\]", q.op_str)
                t = m and text(q.address + q.size + int(m.group(1) + m.group(2), 16))
                if t:
                    seen.append(t[:60])
                last = (last + [f"{q.mnemonic} {q.op_str}" + (f" ; {t[:60]}" if t else "")])[-14:]
                if q.op_str.endswith(hex(want)):
                    print("  ", hex(q.address), "after", seen[-3:], "|", " | ".join(last))
    if words and words[0] == "table":  # rows that begin with 1, 2, 3
        for n, a, z in p.lines:
            if n == "__const" and z:
                b = p.read(a, z)
                for i in range(0, z - 0x200, 8):
                    if b[i:i + 4] == b"\1\0\0\0":
                        for step in range(0x48, 0xC0, 8):
                            if b[i + step:i + step + 4] == b"\2\0\0\0" and b[i + 2 * step:i + 2 * step + 4] == b"\3\0\0\0" and len(set(b[i:i + step])) > 6:
                                print("TABLE", hex(a + i), "step", hex(step))
                                for k in range(6):
                                    print("   ", b[i + k * step:i + (k + 1) * step].hex(" ", 4))
        words = words[1:]
    while words and words[0].startswith(("0x", "fn:")):  # one function whole
        if words[0][0] == "f":
            c, m = words[0][3:].split(".")
            a = next(x for x, n in p.names.items() if n[1:] == f"[{c} {m}]")
        else:
            a = int(words[0], 16)
        words = words[1:]
        i = bisect.bisect_right(p.list, a) - 1
        print("####", name(p.list[i]), "called by", [name(x) for x in sorted(calls.get(p.list[i], ()))][:12])
        md = Cs(CS_ARCH_X86, CS_MODE_64) if p.arch.startswith("x86") else Cs(CS_ARCH_ARM64, CS_MODE_ARM)
        page = {}
        for n, q in enumerate(md.disasm(p.read(p.list[i], min(24000, p.list[i + 1] - p.list[i])), p.list[i])):
            t = ""
            m = re.search(r"\[rip ([+-]) (0x[0-9a-f]+)\]", q.op_str)
            if q.mnemonic == "adrp":
                page = {q.op_str.split(",")[0]: int(q.op_str.split("#")[1], 16)}
            elif q.mnemonic == "add" and p.arch.startswith("arm") and "#" in q.op_str and q.op_str.split(", ")[1] in page and q.op_str.count(",") == 2:
                t = text(page[q.op_str.split(", ")[1]] + int(q.op_str.split("#")[1], 16)) or ""
            if m:
                t = text(q.address + q.size + int(m.group(1) + m.group(2), 16)) or ""
            elif q.mnemonic in ("call", "bl", "jmp", "b") and re.fullmatch(r"#?0x[0-9a-f]+", q.op_str):
                t = p.names.get(int(q.op_str.lstrip("#"), 16), "")
            elif re.search(r"0x[2-7][0-9a-f]{7,15}$", q.op_str):
                h = int(q.op_str.split("0x")[-1], 16)
                t = repr(h.to_bytes(8, "little").rstrip(b"\0"))
            print(hex(q.address), q.mnemonic, q.op_str, "; " + t if t else "")
    if words and words[0] == "classes":
        by = collections.defaultdict(list)
        for a, n in sorted(p.names.items()):
            by[n[2:].split(" ")[0]].append(n[0] + n[:-1].split(" ", 1)[1])
        for c, m in sorted(by.items()):
            if re.search(words[1], c):
                print("CLASS", c, m)
        words = words[2:]
    for word in words:
        print("####", word)
        for f, ts in sorted(uses.items()):
            if any(re.search(word, t) for t in ts) or word.startswith('=') and word[1:] in name(f):
                print("  FUNCTION", name(f), "| called by", [name(x) for x in sorted(calls.get(f, ()))][:8])
                print("     texts", list(dict.fromkeys(ts))[:show])
    return uses, calls, name


if __name__ == "__main__":
    e, im, v = volume(sys.argv[1])
    print("##", e["version"], e["build"], *sys.argv[2:4])
    if sys.argv[2] == "helper":
        p = from_file(halves(v.open(HELPER))[sys.argv[3]], sys.argv[3])
    else:
        try:
            v.find(FOLDER + "/dyld_shared_cache_" + sys.argv[3])
        except FileNotFoundError:
            v = cryptex(im)
        p = from_cache(v, sys.argv[3])
    print(len(p.list), "functions,", len(p.names), "names")
    study(p, sys.argv[4:])
