#!/usr/bin/env python3
"""links.py imports FOLDER: what each Mach-O program in FOLDER takes from which library, as JSON.
links.py check IMPORTS FOLDER: which of it the shared library cache in FOLDER (dyld_shared_cache_arm64e and its parts) doesn't have. Nothing of Apple's is run or printed but names."""
import json, mmap, pathlib, struct, sys

UNDEFINED, WEAK_REF, WEAK_LIB = 0x01, 0x40, 0x80000018


def commands(b, at=0):
    n, = struct.unpack_from("<I", b, at + 16)
    p = at + 32
    for _ in range(n):
        c, s = struct.unpack_from("<2I", b, p)
        yield c, p
        p += s


text = lambda b, p: b[p:b.find(b"\0", p)].decode()


def imports(b):
    libs, out, symbols = [], {}, None
    for c, p in commands(b):
        if c in (0xC, WEAK_LIB, 0x8000001F, 0x80000023):
            libs.append((text(b, p + struct.unpack_from("<I", b, p + 8)[0]), c == WEAK_LIB))
        elif c == 2:
            symbols = struct.unpack_from("<4I", b, p + 8)
    at, n, names, _ = symbols
    for i in range(n):
        s, kind, _, desc, _ = struct.unpack_from("<IBBHQ", b, at + 16 * i)
        if kind & 0xEF == UNDEFINED and 0 < desc >> 8 <= len(libs):
            lib, weak = libs[(desc >> 8) - 1]
            out.setdefault(lib, []).append(text(b, names + s) + ("?" if weak or desc & WEAK_REF else ""))
    return {k: sorted(v) for k, v in out.items()}


class Cache:
    def __init__(self, folder):
        self.maps, self.images, self.known = [], {}, {}
        files = [p for p in pathlib.Path(folder).rglob("dyld_shared_cache_arm64e*") if p.suffix not in (".map", ".symbols", ".atlas") and "DriverKit" not in p.parts]
        for p in sorted(files):
            with open(p, "rb") as f:
                b = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
            at, n = struct.unpack_from("<2I", b, 16)
            for i in range(n):
                self.maps.append((*struct.unpack_from("<3Q", b, at + 32 * i), b))
            where = 24 if at < 0x1C8 or struct.unpack_from("<I", b, 0x1C4)[0] == 0 else 0x1C0
            first, count = struct.unpack_from("<2I", b, where)
            for i in range(count):
                address, _, _, path, _ = struct.unpack_from("<3Q2I", b, first + 32 * i)
                self.images[text(b, path)] = address

    def at(self, address):
        for a, n, o, b in self.maps:
            if a <= address < a + n:
                return b, address - a + o
        raise ValueError("outside the cache")

    def exports(self, lib):
        if lib in self.known:
            return self.known[lib]
        out = self.known[lib] = set()
        b, at = self.at(self.images[lib])
        edit = trie = None
        for c, p in commands(b, at):
            if c == 0x19 and b[p + 8:p + 18] == b"__LINKEDIT":
                edit = struct.unpack_from("<3Q", b, p + 24)
            elif c == 0x80000033:
                trie = struct.unpack_from("<2I", b, p + 8)
            elif c in (0x22, 0x80000022):
                trie = struct.unpack_from("<2I", b, p + 40)
            elif c == 0x8000001F and (r := text(b, p + struct.unpack_from("<I", b, p + 8)[0])) in self.images:
                out |= self.exports(r)
        if trie and trie[1]:
            t, o = self.at(edit[0] + trie[0] - edit[2])
            self.walk(t[o:o + trie[1]], out)
        return out

    @staticmethod
    def walk(t, out):
        def number(p):
            v = s = 0
            while True:
                v, s, p = v | (t[p] & 127) << s, s + 7, p + 1
                if t[p - 1] < 128:
                    return v, p
        todo = [(0, b"")]
        while todo:
            p, name = todo.pop()
            size, p = number(p)
            if size:
                out.add(name.decode())
            p += size
            for _ in range(t[p]):
                e = t.find(b"\0", p + 1)
                to, q = number(e + 1)
                todo.append((to, name + t[p + 1:e]))
                p = q - 1


def main():
    if sys.argv[1] == "imports":
        out = {}
        for p in sorted(pathlib.Path(sys.argv[2]).iterdir()):
            b = p.read_bytes() if p.is_file() else b""
            if b[:4] == b"\xcf\xfa\xed\xfe":
                out[p.name] = imports(b)
        json.dump(out, sys.stdout, indent=1)
        return 0
    c, bad = Cache(sys.argv[3]), 0
    print(len(c.images), "libraries in the cache")
    for program, libs in json.load(open(sys.argv[2])).items():
        for lib, names in libs.items():
            if lib not in c.images:
                print(program, "no", lib)
                bad = 1
                continue
            lost = [n for n in names if not n.endswith("?") and n not in c.exports(lib)]
            print(program, lib.rsplit("/", 1)[1], "%d names," % len(names), "missing: " + " ".join(lost) if lost else "all there")
            bad |= bool(lost)
    return bad


if __name__ == "__main__":
    sys.exit(main())
