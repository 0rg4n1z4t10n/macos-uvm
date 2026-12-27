#!/usr/bin/env python3
"""library.py CACHES LIBRARY REGEX [NAME...]: functions of a library in macOS's shared cache whose name, calls or messages match, or that have one of the names: whom they call, what they say and which values they
compare with, in order. No code."""
import bisect, re, struct, sys
from asks import mask
from links import Cache, commands, text


class Library:
    def __init__(self, cache, path):
        self.c, self.path = cache, path
        b, at = cache.at(cache.images[path])
        self.base, self.sections, self.names, self.starts = min(m[0] for m in cache.maps), [], {}, []
        edit = sym = starts = base = None
        for c, p in commands(b, at):
            if c == 0x19:
                name = b[p + 8:p + 24].rstrip(b"\0")
                if name == b"__LINKEDIT":
                    edit = struct.unpack_from("<3Q", b, p + 24)
                if name == b"__TEXT":
                    base, = struct.unpack_from("<Q", b, p + 24)
                for i in range(struct.unpack_from("<I", b, p + 64)[0]):
                    q = p + 72 + 80 * i
                    self.sections.append((b[q:q + 16].rstrip(b"\0").decode(), *struct.unpack_from("<2Q", b, q + 32)))
            elif c == 2:
                sym = struct.unpack_from("<4I", b, p + 8)
            elif c == 0x26:
                starts = struct.unpack_from("<2I", b, p + 8)
        e, o = cache.at(edit[0])
        o -= edit[2]
        for i in range(sym[1]):
            s, t, _, _, v = struct.unpack_from("<IBBHQ", e, o + sym[0] + 16 * i)
            if t & 0xE == 0xE and not t & 0xE0 and v:
                n = text(e, o + sym[2] + s)
                if n != "<redacted>":
                    self.names[v] = n
        p, v = o + starts[0], base
        end = p + starts[1]
        while p < end:
            x = n = 0
            while True:
                x |= (e[p] & 0x7F) << n
                n, p = n + 7, p + 1
                if e[p - 1] < 128:
                    break
            if not x:
                break
            v += x
            self.starts.append(v)
        self.known = {}

    def word(self, va, form="<I"):
        b, o = self.c.at(va)
        return struct.unpack_from(form, b, o)[0]

    def pointer(self, va):
        v = self.word(va, "<Q")
        for x in (v & 0x7FFFFFFFFFF, self.base + (v & 0x3FFFFFFFF), self.base + (v & 0xFFFFFFFF)):
            try:
                self.c.at(x)
                return x
            except ValueError:
                pass
        return None

    def string(self, va):
        try:
            b, o = self.c.at(va)
        except ValueError:
            return None
        s = b[o:o + 200].split(b"\0")[0]
        return s.decode() if len(s) > 2 and all(32 <= c < 127 or c in (9, 10) for c in s) else None

    def said(self, va, section=None):
        name = next((n for n, a, z in self.sections if a <= va < a + z), "")
        if name == "__cfstring" or not name:
            try:
                p = self.pointer(va + 16)
            except ValueError:
                return None
            s = self.string(p) if p else None
            if s or name:
                return s and "@" + s
        return self.string(va) if "string" in name or "methname" in name or name == "__oslogstring" else None

    def name(self, va, deep=3):
        if va in self.names:
            return self.names[va]
        if va in self.known:
            return self.known[va]
        out, reg = None, {}
        try:
            for i in range(8 if deep else 0):
                x, at = self.word(va + 4 * i), va + 4 * i
                if x & 0x9F000000 == 0x90000000:
                    imm = (x >> 5 & 0x7FFFF) << 2 | x >> 29 & 3
                    reg[x & 31] = (at & ~0xFFF) + ((imm - (1 << 21) if imm >> 20 else imm) << 12)
                elif x & 0xFFC00000 == 0x91000000 and x >> 5 & 31 in reg:
                    reg[x & 31] = reg[x >> 5 & 31] + (x >> 10 & 0xFFF)
                elif x & 0xFFC00000 == 0xF9400000 and x >> 5 & 31 in reg:
                    p = self.pointer(reg[x >> 5 & 31] + 8 * (x >> 10 & 0xFFF))
                    if x & 31 == 1:
                        out = "[" + (self.string(p) or "?") + "]"
                        break
                    reg[x & 31] = p
                    if x & 31 == 16 and p:
                        out = self.name(p, deep - 1)
                        break
                elif x >> 26 == 5:
                    imm = x & 0x3FFFFFF
                    out = self.name(at + 4 * (imm - (1 << 26) if imm >> 25 else imm), deep - 1)
                    break
                elif x & 0xFFFFF000 == 0xD71F0000 or x & 0xFFFFFC1F == 0xD61F0000:
                    r = reg.get(x >> 5 & 31)
                    out = self.name(r, deep - 1) if r else None
                    break
                else:
                    break
        except (ValueError, TypeError):
            pass
        self.known[va] = out or self.others(va) or "f%x" % (va & 0xFFFFFFF)
        return self.known[va]

    def others(self, va):
        """The name that another library gives this place."""
        if not hasattr(self.c, "places"):
            self.c.places = {}
        images = sorted((a, p) for p, a in self.c.images.items())
        i = bisect.bisect_right(images, (va, "~")) - 1
        if i < 0 or images[i][1] == self.path:
            return None
        lib = images[i][1]
        if lib not in self.c.places:
            try:
                self.c.places[lib] = Library(self.c, lib).names
            except (ValueError, TypeError, struct.error):
                self.c.places[lib] = {}
        return self.c.places[lib].get(va) or lib.rsplit("/", 1)[1] + "+%x" % (va - images[i][0])

    def function(self, f, limit=0x3000):
        i = bisect.bisect_right(self.starts, f)
        end = min(self.starts[i] if i < len(self.starts) else f + limit, f + limit)
        b, o = self.c.at(f)
        out, page, const = [], {}, {}
        for k, x in enumerate(struct.unpack_from("<%dI" % ((end - f) // 4), b, o)):
            at = f + 4 * k
            if x >> 26 in (0x25, 5):
                imm = x & 0x3FFFFFF
                to = at + 4 * (imm - (1 << 26) if imm >> 25 else imm)
                if x >> 26 == 0x25 or not f <= to < end:
                    out.append(self.name(to) + ("(%s)" % ",".join("%#x" % const[r] for r in sorted(const))) if const else self.name(to))
                const = {}
            elif x & 0x9F000000 == 0x90000000:
                imm = (x >> 5 & 0x7FFFF) << 2 | x >> 29 & 3
                page[x & 31] = (at & ~0xFFF) + ((imm - (1 << 21) if imm >> 20 else imm) << 12)
            elif x & 0xFFC00000 == 0x91000000 and x >> 5 & 31 in page:
                s = self.said(page[x >> 5 & 31] + (x >> 10 & 0xFFF))
                if s:
                    out.append(repr(s))
            elif x & 0xFFC00000 == 0xF9400000 and x >> 5 & 31 in page:
                try:
                    p = self.pointer(page[x >> 5 & 31] + 8 * (x >> 10 & 0xFFF))
                    n = p and (self.string(p) if x & 31 == 1 else self.name(p) if p in self.names else None)
                    if n:
                        out.append("{" + n + "}")
                except ValueError:
                    pass
            elif x & 0x9F000000 == 0x10000000:
                imm = (x >> 5 & 0x7FFFF) << 2 | x >> 29 & 3
                s = self.said(at + (imm - (1 << 21) if imm >> 20 else imm))
                if s:
                    out.append(repr(s))
            elif x & 0x7F80001F == 0x7100001F:
                out.append("=%#x?" % (x >> 10 & 0xFFF))
            elif x & 0x7F80001F == 0x7200001F:
                out.append("&%#x?" % mask(x))
            elif x & 0x7E000000 == 0x36000000:
                out.append("bit%d%s" % ((x >> 26 & 32) | (x >> 19 & 31), "?" if x >> 24 & 1 else "!"))
            elif x & 0x7F000000 in (0x34000000, 0x35000000):
                out.append("0?")
            elif x & 0x7FE00000 == 0x52800000 and x & 31 < 8:
                const[x & 31] = x >> 5 & 0xFFFF
            elif x in (0xD65F0FFF, 0xD65F0BFF, 0xD65F03C0):
                out.append("RETURN" + ("(%#x)" % const[0] if 0 in const else ""))
                const = {}
        return out


def main():
    cache = Cache(sys.argv[1])
    lib = next((p for p in cache.images if p.endswith(sys.argv[2])), None)
    if not lib:
        return print("no", sys.argv[2])
    l, want, names = Library(cache, lib), re.compile(sys.argv[3]), sys.argv[4:]
    print("##", lib, len(l.starts), "functions,", len(l.names), "names")
    for f in l.starts:
        if l.name(f, 0) in names:
            print("#", l.name(f, 0), "\n  ", " ".join(l.function(f))[:3500])
        elif sys.argv[3]:
            xs = l.function(f)
            if want.search(l.name(f, 0)) or any(want.search(x) for x in xs):
                print("#", l.name(f, 0), "\n  ", " ".join(xs)[:2500])


if __name__ == "__main__":
    main()
