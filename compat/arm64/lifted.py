#!/usr/bin/env python3
"""lifted.py BUILD LIFT.SO OUT LIBRARY...: takes libraries out of a system's library cache with old/lift.c and checks each file against the cache, word by word, without using lift.c's own reading. Prints counts only."""
import bisect, ctypes, hashlib, os, struct, sys
from collections import Counter
from look import volume

lib11 = {"__name__": "lib11"}
exec(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib11.py")).read().split("\n_, im, v = volume")[0], lib11)
READ = ctypes.CFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_size_t)


def uleb(b, p):
    v = s = 0
    while True:
        x = b[p]; p += 1; v |= (x & 127) << s; s += 7
        if x < 128: return v, p


def names(b):
    out, todo = {}, [(0, b"")] if b else []
    while todo:
        p, so = todo.pop(); n, p = uleb(b, p); q = p + n
        if n:
            f, p = uleb(b, p); v, p = uleb(b, p)
            out[so.decode()] = (f, v, b[p:b.index(b"\0", p)].decode("latin1") if f & 8 else "")
        for _ in range(b[q]) if b[q] else ():
            pass
        k = b[q]; q += 1
        for _ in range(k):
            e = b.index(b"\0", q); t = b[q:e]; to, q = uleb(b, e + 1); todo.append((to, so + t))
    return out


def commands(b):
    q = 32
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        k, s = struct.unpack_from("<2I", b, q); yield k, b[q:q + s]; q += s


class Cache:
    def __init__(self, held):
        self.c, self.seen = held, {}
        at, n = struct.unpack("<2I", held.read(0x138, 8))
        self.maps = [struct.unpack("<5Q2I", held.read(at + 56 * i, 48)) for i in range(n)]
        at, n = struct.unpack("<2I", held.read(24, 8)); d = held.read(at, 32 * n)
        self.images = {held.text(struct.unpack_from("<I", d, 32 * i + 24)[0]): struct.unpack_from("<Q", d, 32 * i)[0] for i in range(n)}

    def at(self, va, n):
        a, _, o = next(m[:3] for m in self.maps if m[0] <= va < m[0] + m[1])
        return self.c.read(o + va - a, n)

    def text(self, va):
        a, _, o = next(m[:3] for m in self.maps if m[0] <= va < m[0] + m[1])
        return self.c.text(o + va - a)

    def library(self, path):
        if path not in self.seen:
            va = self.images[path]; h = self.at(va, 32); h += self.at(va + 32, struct.unpack_from("<I", h, 20)[0])
            needs, passed, trie = [], [], b""
            for k, c in commands(h):
                if k in (0xC, 0x80000018, 0x8000001F, 0x80000023):
                    needs.append(c[struct.unpack_from("<I", c, 8)[0]:].split(b"\0")[0].decode())
                    if k == 0x8000001F: passed.append(needs[-1])
                if k == 0x80000033: trie = self.c.read(*struct.unpack_from("<2I", c, 8))
                if k & 0x7FFFFFFF == 0x22: trie = self.c.read(*struct.unpack_from("<2I", c, 40))
            self.seen[path] = va, h, needs, passed, names(trie)
        return self.seen[path]

    def find(self, path, name):
        va, _, needs, passed, out = self.library(path)
        if name in out:
            f, v, other = out[name]
            return self.find(needs[v - 1], other or name) if f & 8 else v if f & 3 == 2 else va + v
        for p in passed:
            got = self.find(p, name)
            if got: return got
        return 0

    def pointers(self, lo, hi):
        """Every pointer the cache lists between two addresses: place, target, form."""
        m = next(m for m in self.maps if m[0] <= lo < m[0] + m[1])
        v, size, n, base = struct.unpack("<3I4xQ", self.c.read(m[3], 24)); assert v == 3
        for p in range((lo - m[0]) // size, (hi - 1 - m[0]) // size + 1):
            at, = struct.unpack("<H", self.c.read(m[3] + 24 + 2 * p, 2))
            if at == 0xFFFF: continue
            while True:
                a = m[0] + p * size + at; x, = struct.unpack("<Q", self.at(a, 8))
                if lo <= a < hi:
                    yield a, ((x & 0xFFFFFFFF) + base, x >> 32 & 0x7FFFF, True) if x >> 63 else (x & (1 << 43) - 1, x >> 43 & 0xFF, False)
                if not x >> 51 & 0x7FF: break
                at += 8 * (x >> 51 & 0x7FF)


def check(cache, path, b):
    va, old, _, _, _ = cache.library(path)
    n = Counter(); segs, sects, blobs, needs = [], [], {}, []
    for k, c in commands(b):
        if k == 0x19:
            name, a, z, o, fz, _, prot, ns, _ = struct.unpack_from("<16s4Q4I", c, 8); segs.append((name.rstrip(b"\0").decode(), a, z, o, fz, prot))
            assert not a & 0x3FFF and not o & 0x3FFF and fz <= z and o + fz <= len(b)
            for i in range(ns):
                s, g, x, y, at = struct.unpack_from("<16s16s2QI", c, 72 + 80 * i); sects.append((s.rstrip(b"\0").decode(), x, y)); assert a <= x and x + y <= a + z and at - o == x - a and g == name
        if k in (0x80000034, 0x80000033, 0x1D): blobs[k] = struct.unpack_from("<2I", c, 8)
        if k in (0xC, 0x80000018, 0x8000001F): needs.append(c[struct.unpack_from("<I", c, 8)[0]:].split(b"\0")[0].decode())
    assert all(x[1] + x[2] == y[1] and x[3] + x[4] == y[3] for x, y in zip(segs, segs[1:])), segs
    was = []
    for k, c in commands(old):
        if k == 0x19 and not c[8:].startswith(b"__LINKEDIT"):
            for i in range(struct.unpack_from("<I", c, 64)[0]):
                s, x, y = struct.unpack_from("<16s16x2Q", c, 72 + 80 * i); was.append((s.rstrip(b"\0").decode(), x, y))
    left = list(sects); pairs = []
    for s, x, y in was:
        t = next(t for t in left if t[0] == s and (t[2] == y or not y) and (t[1] & 0xFFF == x & 0xFFF or not y)); left.remove(t); pairs.append((s, x, t[1], y))
    assert not left
    new = lambda a: next((t + a - x for _, x, t, y in pairs if y and x <= a <= x + y), a - va if va <= a < min(x for _, x, _, y in pairs if y) else None)
    text = lambda a: b[a:b.index(b"\0", a)].decode("latin1")

    at, _ = blobs[0x80000034]; _, starts, imports, symbols, many, form, _ = struct.unpack_from("<7I", b, at); assert form == 2
    named = []
    for i in range(many):
        w, more = struct.unpack_from("<Ii", b, at + imports + 8 * i); so = text(at + symbols + (w >> 9)); to = cache.find(needs[(w & 0xFF) - 1], so); assert to, so; named.append((so, to + more))
    have = {}
    for i in range(struct.unpack_from("<I", b, at + starts)[0]):
        o, = struct.unpack_from("<I", b, at + starts + 4 + 4 * i)
        if not o: continue
        o += at + starts; _, page, kind, seg, _, pages = struct.unpack_from("<I2HQIH", b, o); assert (page, kind, seg) == (0x4000, 1, segs[i][1])
        for p in range(pages):
            f, = struct.unpack_from("<H", b, o + 22 + 2 * p)
            if f == 0xFFFF: continue
            while True:
                a = seg + p * page + f; x, = struct.unpack_from("<Q", b, a)
                signed, bind = x >> 63, x >> 62 & 1
                have[a] = (named[x & 0xFFFF][1] if bind else x & 0xFFFFFFFF if signed else x & (1 << 43) - 1, x >> 32 & 0x7FFFF if signed else 0 if bind else x >> 43 & 0xFF, bool(signed), bool(bind))
                if not x >> 51 & 0x7FF: break
                f += 8 * (x >> 51 & 0x7FF)
    own = {}
    for s, x, t, y in pairs:
        if not y or s in ("__bss", "__common") or next(q for q in segs if q[1] <= t < q[1] + q[2])[0] == "__TEXT": continue
        for a, (to, meta, signed) in cache.pointers(x, x + y):
            got = have.pop(t + a - x, None); here = new(to)
            if got is None:
                assert s == "__data", (s, hex(a)); n["protocol classes left to the system"] += 1; continue
            assert got[1:3] == (meta, signed), (s, hex(a - va), got, meta, signed)
            if got[3]: assert got[0] == to and here is None; n["names"] += 1
            elif here is not None: assert got[0] == here, (s, hex(a - va)); n["own"] += 1
            elif to < cache.maps[1][0]: assert text(got[0]) == cache.text(to); n["texts"] += 1; own.setdefault(got[0], t + a - x) if s == "__objc_selrefs" else None
            else:
                assert text(struct.unpack_from("<Q", b, got[0] + 8)[0] & (1 << 43) - 1) == cache.text(struct.unpack("<Q", cache.at(to + 8, 8))[0] & (1 << 43) - 1); n["protocols"] += 1
        d, e = cache.at(x, y), b[t:t + y]; ptr = {a - x for a, _ in cache.pointers(x, x + y)}
        for i in range(0, y - 7, 8):
            if i not in ptr and d[i:i + 8] != e[i:i + 8]: n["other words changed in " + s] += 1
    assert not have, len(have)
    refs = {v for v in own.values()}
    page = lambda w, a: (a & ~0xFFF) + ((((w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3) ^ 0x100000) - 0x100000) * 4096
    for s, x, t, y in pairs:
        if s in ("__text", "__auth_stubs", "__stubs"):
            d, e = struct.unpack("<%dI" % (y // 4), cache.at(x, y)), struct.unpack_from("<%dI" % (y // 4), b, t); regs = {}
            for i, (o, w) in enumerate(zip(d, e)):
                if o & 0x9F000000 == 0x90000000:
                    assert w & 0x9F00001F == o & 0x9F00001F; g, h = page(o, x + 4 * i), page(w, t + 4 * i); regs[o & 31] = (g, h)
                    ok = [q for _, z, k, l in pairs if l for q in [h - (k & ~0xFFF)] if g - (z & ~0xFFF) == q and 0 <= q <= l + 0xFFF] or g - va == h
                    n["pages kept" if ok else "pages to a selector"] += 1
                    if not ok: assert cache.maps[0][0] <= g < cache.maps[1][0] and any(r & ~0xFFF == h for r in refs)
                elif o != w:
                    r = o >> 5 & 31; g, h = regs[r]; assert o & 0xFFC00000 == 0x91000000 and w & 0xFFC00000 == 0xF9400000 and o & 0x3FF == w & 0x3FF
                    ref = h + (w >> 10 & 0xFFF) * 8; assert ref in refs; q, = struct.unpack_from("<Q", b, ref); assert text(q & (1 << 43) - 1) == cache.text(g + (o >> 10 & 0xFFF)); n["selector loads"] += 1
                elif o & 0xFFC00000 == 0x91000000 and (o >> 5 & 31) in regs and False: pass
        if s == "__objc_methlist":
            a = 0
            while a + 8 <= y:
                f, k = struct.unpack("<2I", cache.at(x + a, 8)); f2, k2 = struct.unpack_from("<2I", b, t + a)
                if not f and not k: a += 8; continue
                assert k == k2 and f2 == 0x8000000C, hex(f2)
                for i in range(k):
                    p = a + 8 + 12 * i; o, w = struct.unpack("<3i", cache.at(x + p, 12)), struct.unpack_from("<3i", b, t + p); ref = t + p + w[0]; assert ref in refs
                    q, = struct.unpack_from("<Q", b, ref); assert text(q & (1 << 43) - 1) == cache.text(x + p + o[0]) and text(t + p + 4 + w[1]) == cache.text(x + p + 4 + o[1])
                    assert o[2] == w[2]; n["methods"] += 1
                a = (a + 8 + 12 * k + 7) & ~7; n["lists"] += 1
        if s in ("__cstring", "__const", "__oslogstring") and t < segs[0][2]: assert cache.at(x, y) == b[t:t + y]; n["plain sections"] += 1
        if s in ("__gcc_except_tab", "__eh_frame", "__unwind_info"):
            d, e = cache.at(x, y), b[t:t + y]; i = 0
            while i < y:
                if d[i] == e[i]: i += 1; continue
                j = next(j for j in range(i, i - 4, -1) if j >= 0 and j + 4 <= y and new((va if s == "__unwind_info" else x + j) + struct.unpack_from("<i", d, j)[0]) == (0 if s == "__unwind_info" else t + j) + struct.unpack_from("<i", e, j)[0]); n["unwinding"] += 1; i = j + 4
    o, z = blobs[0x1D]; assert b[o:o + 4] == bytes.fromhex("fade0cc0"); d = b[o + 20:]; size, = struct.unpack_from(">I", d, 4); h, _, _, k, end = struct.unpack_from(">5I", d, 16); assert end == o
    assert all(hashlib.sha256(b[4096 * i:min(4096 * i + 4096, end)]).digest() == d[h + 32 * i:h + 32 * i + 32] for i in range(k)) and k == (end + 4095) // 4096
    n["code pages signed"] = k
    t, z = blobs[0x80000033]; mine = names(b[t:t + z]); theirs = cache.library(path)[4]; assert mine and mine.keys() == theirs.keys()
    for k, (f, a, other) in theirs.items(): assert mine[k] == ((f, a, other) if f & 8 or f & 3 == 2 else (f, new(va + a), other)), k
    n["exports"] = len(mine)
    return hashlib.sha256(d[:size]).digest()[:20], dict(n)


if __name__ == "__main__":
    held = lib11["Held"](volume(sys.argv[1])[2], "/System/Library/dyld/dyld_shared_cache_arm64e"); cache = Cache(held)
    read = 0
    def reader(_, at, to, n):
        global read
        if at + n > held.f.size: return False
        read += n; ctypes.memmove(to, held.read(at, n), n); return True
    c = ctypes.CDLL(sys.argv[2]); c.lift.restype = ctypes.c_bool; call = READ(reader)
    for path in sys.argv[4:]:
        out = os.path.join(sys.argv[3], os.path.basename(path)); h, why = (ctypes.c_uint8 * 20)(), ctypes.create_string_buffer(200); read = 0
        ok = c.lift(call, None, path.encode(), out.encode(), h, why)
        print(sys.argv[1], os.path.basename(path), "written:" if ok else "REFUSED:", why.value.decode(), "| read %.1f MB, %d pieces of 1 MB held" % (read / 1e6, len(held.got)), flush=True)
        if not ok: continue
        same, n = check(cache, path, open(out, "rb").read()); assert same == bytes(h); print("   checked:", n, flush=True)
