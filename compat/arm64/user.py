#!/usr/bin/env python3
"""user.py PROGRAM REGEX: the functions of one of macOS's own programs whose calls or messages match, with what they call and say, in order. Names, messages and small constants only."""
import bisect, re, struct, sys
import numpy as np


class Program:
    def __init__(self, b):
        at = 0
        if b[:4] == b"\xca\xfe\xba\xbe":
            parts = [struct.unpack_from(">5I", b, 8 + 20 * i) for i in range(struct.unpack_from(">I", b, 4)[0])]
            at = next(o for cpu, sub, o, n, a in parts if cpu == 0x100000C)
        self.b = b = b[at:]
        self.sections, names, p, sym, ind, starts, base = [], {}, 32, None, None, None, None
        for _ in range(struct.unpack_from("<I", b, 16)[0]):
            c, s = struct.unpack_from("<2I", b, p)
            if c == 0x19:
                va, _, fo, _ = struct.unpack_from("<4Q", b, p + 24)
                if b[p + 8:p + 24].rstrip(b"\0") == b"__TEXT":
                    base = va
                for i in range(struct.unpack_from("<I", b, p + 64)[0]):
                    q = p + 72 + 80 * i
                    self.sections.append((b[q:q + 16].rstrip(b"\0").decode(), *struct.unpack_from("<2QI", b, q + 32), *struct.unpack_from("<3I", b, q + 64)))
            elif c == 2:
                sym = struct.unpack_from("<4I", b, p + 8)
            elif c == 0xB:
                ind = struct.unpack_from("<2I", b, p + 56)
            elif c == 0x26:
                starts = struct.unpack_from("<2I", b, p + 8)
            p += s
        def symbol(i):
            o = sym[2] + struct.unpack_from("<I", b, sym[0] + 16 * i)[0]
            return b[o:b.index(b"\0", o)].decode()
        for i in range(sym[1]):
            _, t, _, _, v = struct.unpack_from("<IBBHQ", b, sym[0] + 16 * i)
            if t & 0xE == 0xE and not t & 0xE0:
                names[v] = symbol(i)
        for name, va, size, off, flags, r1, r2 in self.sections:
            step = r2 if flags & 0xFF == 8 else 8 if flags & 0xFF in (6, 7) else 0
            for i in range(size // step if step else 0):
                k = struct.unpack_from("<I", b, ind[0] + 4 * (r1 + i))[0]
                if k < sym[1]:
                    names[va + step * i] = symbol(k)
        self.names, v, p, self.starts = names, base, starts[0], []
        while p < starts[0] + starts[1]:
            x = n = 0
            while True:
                x |= (b[p] & 0x7F) << n
                n += 7
                p += 1
                if not b[p - 1] & 0x80:
                    break
            if not x:
                break
            v += x
            self.starts.append(v)

    def text(self, va):
        for name, a, n, off, *_ in self.sections:
            if a <= va < a + n and off:
                o = off + va - a
                if name in ("__cfstring",):
                    return self.text(struct.unpack_from("<Q", self.b, o + 16)[0] & 0xFFFFFFFFF | 0) or None
                if "string" in name or name == "__const":
                    s = self.b[o:o + 300].split(b"\0")[0]
                    if len(s) > 2 and all(32 <= c < 127 or c in (9, 10) for c in s):
                        return s.decode()
        return None

    def name(self, v):
        return self.names.get(v) or "f%x" % (v & 0xFFFFFFF)

    def walk(self):
        """For each function: its calls and texts in the order they stand."""
        out = {}
        for name, va, size, off, *_ in self.sections:
            if name != "__text":
                continue
            w = np.frombuffer(self.b, "<u4", size // 4, off)
            x0 = {}
            for i, x in enumerate(w.tolist()):
                at = va + 4 * i
                k = bisect.bisect_right(self.starts, at) - 1
                f = self.starts[k] if k >= 0 else va
                if x >> 26 in (0x25, 5):
                    imm = x & 0x3FFFFFF
                    to = at + 4 * (imm - (1 << 26) if imm >> 25 else imm)
                    if x >> 26 == 0x25 or to in self.names or to in self.starts_set():
                        out.setdefault(f, []).append(("call", to, x0.get(0)))
                    x0 = {}
                elif x & 0xFFE0001F in (0x52800000 | r for r in range(3)):
                    x0[x & 31] = x >> 5 & 0xFFFF
                elif x & 0x9F000000 == 0x90000000 and i + 1 < len(w):
                    for j in range(i + 1, min(i + 6, len(w))):
                        y = int(w[j])
                        if y & 0xFFC003E0 == 0x91000000 | (x & 31) << 5:
                            imm = (x >> 5 & 0x7FFFF) << 2 | x >> 29 & 3
                            to = (at & ~0xFFF) + ((imm - (1 << 21) if imm >> 20 else imm) << 12) + (y >> 10 & 0xFFF)
                            t = self.text(to)
                            if t:
                                out.setdefault(f, []).append(("text", t, None))
                            break
                elif x & 0x9F000000 == 0x10000000:
                    imm = (x >> 5 & 0x7FFFF) << 2 | x >> 29 & 3
                    t = self.text(at + (imm - (1 << 21) if imm >> 20 else imm))
                    if t:
                        out.setdefault(f, []).append(("text", t, None))
        return out

    def starts_set(self):
        if not hasattr(self, "_s"):
            self._s = set(self.starts)
        return self._s


def main():
    p, want = Program(open(sys.argv[1], "rb").read()), re.compile(sys.argv[2])
    all_, by = p.walk(), {}
    for f, xs in all_.items():
        for kind, v, _ in xs:
            if kind == "call":
                by.setdefault(v, set()).add(f)
    print(len(all_), "functions")
    for f, xs in all_.items():
        if any(want.search(p.name(v) if kind == "call" else v) for kind, v, _ in xs) or want.search(p.name(f)):
            print("##", p.name(f), "<-", " ".join(sorted(p.name(x) for x in by.get(f, ())))[:300])
            print("  ", " ".join((p.name(v) + ("(%#x)" % c if c is not None else "")) if kind == "call" else repr(v[:160]) for kind, v, c in xs)[:3500])


if __name__ == "__main__":
    main()
