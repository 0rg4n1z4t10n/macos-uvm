"""Reads single files out of a system disk image inside a restore image on Apple's server: ranges of the image, its compressed blocks, the APFS volume in it (sealed ones too), files that macOS keeps compressed, and single programs of the dyld shared cache.
Written from Apple's File System Reference and the open descriptions of the disk image format."""
import bisect, bz2, collections, ctypes, ctypes.util, functools, lzma, pathlib, plistlib, struct, subprocess, tempfile, zlib

lib = ctypes.util.find_library("lzfse")
lib = ctypes.CDLL(lib) if lib else None


def lzfse(b, size):
    if lib:
        out = ctypes.create_string_buffer(size + 16)
        lib.lzfse_decode_buffer.restype = ctypes.c_size_t
        n = lib.lzfse_decode_buffer(out, ctypes.c_size_t(size + 16), b, ctypes.c_size_t(len(b)), None)
        return out.raw[:n]
    with tempfile.NamedTemporaryFile() as f:
        f.write(b)
        f.flush()
        return subprocess.run(["lzfse", "-decode", "-i", f.name], check=True, capture_output=True).stdout


@functools.lru_cache(None)
def unpacker():
    out = tempfile.mkdtemp() + "/lzvn.so"
    subprocess.run(["cc", "-O2", "-Wall", "-shared", "-fPIC", "-o", out, pathlib.Path(__file__).with_name("lzvn.c")], check=True)
    f = ctypes.CDLL(out).lzvn
    f.restype = ctypes.c_size_t
    return f


def lzvn(b, size):
    out = ctypes.create_string_buffer(size)
    n = unpacker()(out, ctypes.c_size_t(size), b, ctypes.c_size_t(len(b)))
    return out.raw[:n]


class Disk:
    """The bytes of a UDIF disk image that lies stored at BASE, SIZE bytes long, behind PART(at, n)."""
    def __init__(self, part, base, size):
        self.part, self.base = part, base
        k = part(base + size - 512, 512)
        if k[:4] != b"koly":
            self.blocks = [(0, size, 1, 0, size)]
            self.starts, self.parts = [0], [0]
            return
        fork, = struct.unpack_from(">Q", k, 24)
        at, n = struct.unpack_from(">2Q", k, 216)
        self.blocks, self.parts = [], []
        for t in plistlib.loads(part(base + at, n))["resource-fork"]["blkx"]:
            d = t["Data"]
            first, _, data = struct.unpack_from(">3Q", d, 8)
            self.parts.append(first * 512)
            for i in range(struct.unpack_from(">I", d, 200)[0]):
                kind, _, s, c, o, l = struct.unpack_from(">2I4Q", d, 204 + 40 * i)
                if kind not in (0x7FFFFFFE, 0xFFFFFFFF) and c:
                    self.blocks.append(((first + s) * 512, c * 512, kind, fork + data + o, l))
        self.blocks.sort()
        self.starts = [b[0] for b in self.blocks]
        self.kept = collections.OrderedDict()

    def block(self, i):
        at, size, kind, o, l = self.blocks[i]
        if i in self.kept:
            self.kept.move_to_end(i)
            return self.kept[i]
        if kind in (0, 2):
            b = bytes(size)
        else:
            b = self.part(self.base + o, l)
            b = {1: lambda: b, 0x80000005: lambda: zlib.decompress(b), 0x80000006: lambda: bz2.decompress(b), 0x80000007: lambda: lzfse(b, size), 0x80000008: lambda: lzma.decompress(b)}[kind]()
        self.kept[i] = b
        if len(self.kept) > 400:
            self.kept.popitem(last=False)
        return b

    def read(self, at, n):
        out = bytearray()
        while n:
            i = bisect.bisect_right(self.starts, at) - 1
            start, size, kind, o, l = self.blocks[i]
            if at >= start + size:
                raise ValueError("outside the disk")
            m = min(n, start + size - at)
            if kind == 1:
                out += self.part(self.base + o + at - start, m)
            else:
                out += self.block(i)[at - start:at - start + m]
            at, n = at + m, n - m
        return bytes(out)


class Volume:
    def __init__(self, disk):
        self.disk = disk
        for p in disk.parts:
            b = disk.read(p, 4096)
            if b[32:36] == b"NXSB":
                break
        else:
            raise ValueError("no APFS container")
        self.at, self.bs = p, struct.unpack_from("<I", b, 36)[0]
        blocks, = struct.unpack_from("<I", b, 104)
        base, = struct.unpack_from("<Q", b, 112)
        best = b
        for i in range(blocks & 0x7FFFFFFF):
            c = self.raw(base + i)
            if c[32:36] == b"NXSB" and struct.unpack_from("<Q", c, 16)[0] > struct.unpack_from("<Q", best, 16)[0]:
                best = c
        omap = self.omap(struct.unpack_from("<Q", best, 160)[0])
        self.vols = []
        for oid in struct.unpack_from("<100Q", best, 184):
            if oid:
                v = self.raw(omap(oid))
                self.vols.append((v[704:960].split(b"\0")[0].decode(), v))
        self.use(max(self.vols, key=lambda x: struct.unpack_from("<Q", x[1], 184)[0])[1])

    def use(self, v):
        self.name = v[704:960].split(b"\0")[0].decode()
        self.raw_super = v
        kind, = struct.unpack_from("<I", v, 116)
        self.where = (lambda o: o) if kind & 0x40000000 else self.omap(*struct.unpack_from("<Q", v, 128), struct.unpack_from("<Q", v, 16)[0])
        self.root, = struct.unpack_from("<Q", v, 136)
        self.sealed = struct.unpack_from("<Q", v, 56)[0] & 0x20
        self.fext = struct.unpack_from("<Q", v, 1032)[0] if self.sealed else 0

    @functools.lru_cache(20000)
    def raw(self, n, count=1):
        return self.disk.read(self.at + n * self.bs, self.bs * count)

    def node(self, b):
        flags, level, n, off, l = struct.unpack_from("<2HI2H", b, 32)
        toc, keys, end = 56 + off, 56 + off + l, len(b) - (40 if flags & 1 else 0)
        out = []
        for i in range(n):
            if flags & 4:
                k, v = struct.unpack_from("<2H", b, toc + 4 * i)
                out.append((b[keys + k:keys + k + 16], b[end - v:end - v + 24]))
            else:
                k, kl, v, vl = struct.unpack_from("<4H", b, toc + 8 * i)
                out.append((b[keys + k:keys + k + kl], b[end - v:end - v + vl]))
        return level, out

    @functools.lru_cache(None)
    def hashed(self, root, where):
        """A tree with hashes numbers its nodes from its root."""
        if root != self.root or where != self.where:
            return self.hashed(self.root, self.where) if where == self.where and root > self.root else 0
        flags, = struct.unpack_from("<I", self.raw(where(root)), self.bs - 40)
        return root if flags & 0x80 and where(root) != root else 0

    def scan(self, root, where, low, high, key):
        """All records with low <= key(k) <= high."""
        level, items = self.node(self.raw(where(root)))
        ks = [key(k) for k, _ in items]
        if not level:
            for k, (a, v) in zip(ks, items):
                if low <= k <= high:
                    yield a, v
            return
        for i, k in enumerate(ks):
            if k <= high and (i + 1 == len(ks) or ks[i + 1] >= low):
                child, = struct.unpack_from("<Q", items[i][1])
                yield from self.scan(child + self.hashed(root, where), where, low, high, key)

    def omap(self, at, xid=1 << 63):
        tree, = struct.unpack_from("<Q", self.raw(at), 48)
        pair = lambda k: struct.unpack_from("<2Q", k)

        @functools.lru_cache(None)
        def find(oid):
            found = [struct.unpack_from("<Q", v, 8)[0] for k, v in self.scan(tree, lambda o: o, (oid, 0), (oid, xid), pair)]
            return found[-1]
        return find

    def records(self, oid, kind):
        key = lambda k: ((h := struct.unpack_from("<Q", k)[0]) & (1 << 60) - 1, h >> 60)
        yield from self.scan(self.root, self.where, (oid, kind), (oid, kind), key)

    @functools.lru_cache(None)
    def dir(self, oid):
        out = {}
        for k, v in self.records(oid, 9):
            n = struct.unpack_from("<I", k, 8)[0] & 0x3FF
            i, _, f = struct.unpack_from("<2QH", v)
            out[k[12:12 + n].rstrip(b"\0").decode("utf-8", "replace")] = (i, f & 15)
        return out

    def find(self, path):
        oid, kind = 2, 4
        for p in path.strip("/").split("/"):
            if p:
                if kind == 10:
                    raise FileNotFoundError(path + " goes over a link")
                d = self.dir(oid)
                if p not in d:
                    raise FileNotFoundError(path)
                oid, kind = d[p]
        return oid, kind

    def xattrs(self, oid):
        out = {}
        for k, v in self.records(oid, 4):
            n, = struct.unpack_from("<H", k, 8)
            f, l = struct.unpack_from("<2H", v)
            out[k[10:10 + n].rstrip(b"\0").decode()] = (f, v[4:4 + l])
        return out

    def inode(self, oid):
        for k, v in self.records(oid, 3):
            private, = struct.unpack_from("<Q", v, 8)
            size, x = 0, 92
            if len(v) > x + 4:
                n, _ = struct.unpack_from("<2H", v, x)
                p = x + 4 + 4 * n
                for i in range(n):
                    t, _, l = struct.unpack_from("<2BH", v, x + 4 + 4 * i)
                    if t == 8:
                        size, = struct.unpack_from("<Q", v, p)
                    p += l + 7 & ~7
            return private, size, struct.unpack_from("<I", v, 68)[0]

    def extents(self, oid):
        if self.sealed:
            pair = lambda k: struct.unpack_from("<2Q", k)
            for k, v in self.scan(self.fext, lambda o: o, (oid, 0), (oid, 1 << 63), pair):
                l, b = struct.unpack_from("<2Q", v)
                yield struct.unpack_from("<Q", k, 8)[0], l & (1 << 56) - 1, b
        else:
            for k, v in self.records(oid, 8):
                l, b = struct.unpack_from("<2Q", v)
                yield struct.unpack_from("<Q", k, 8)[0], l & (1 << 56) - 1, b

    @functools.lru_cache(200)
    def places(self, oid):
        return list(self.extents(oid))

    def stream(self, oid, at, n):
        out = bytearray(n)
        for o, l, b in self.places(oid):
            s, e = max(at, o), min(at + n, o + l)
            if s < e and b:
                x = self.at + b * self.bs + s - o
                out[s - at:e - at] = self.disk.read(x, e - s)
        return bytes(out)

    def size(self, oid):
        private, size, flags = self.inode(oid)
        if flags & 0x20:
            f, d = self.xattrs(oid)["com.apple.decmpfs"]
            return struct.unpack_from("<Q", d, 8)[0]
        return size

    def open(self, path):
        oid, kind = self.find(path)
        return self.content(oid)

    def content(self, oid):
        f = File(self, oid)
        return f.read(0, f.size)

    def walk(self, path):
        oid, kind = self.find(path)
        todo = [(path.rstrip("/"), oid, kind)]
        while todo:
            p, o, k = todo.pop()
            if k == 4:
                todo += [(p + "/" + n, *v) for n, v in sorted(self.dir(o).items(), reverse=True)]
            else:
                yield p, o, k


class File:
    """Any range of a file, also of one that macOS keeps compressed, 64 KB at a time."""
    def __init__(self, vol, oid):
        self.vol, self.kept = vol, {}
        self.private, self.size, flags = vol.inode(oid)
        self.kind = 0
        if not flags & 0x20:
            return
        x = vol.xattrs(oid)
        d = x["com.apple.decmpfs"][1]
        self.kind, self.size = struct.unpack_from("<IQ", d, 4)
        if self.kind & 1:
            self.table, self.rest = [(16, len(d) - 16)], lambda at, n: d[at:at + n]
            return
        f, v = x["com.apple.ResourceFork"]
        if f & 1:
            rid, = struct.unpack_from("<Q", v)
            self.rest = lambda at, n: vol.stream(rid, at, n)
        else:
            self.rest = lambda at, n: v[at:at + n]
        if self.kind == 4:
            o, = struct.unpack_from(">I", self.rest(0, 4))
            n, = struct.unpack_from("<I", self.rest(o + 4, 4))
            self.table = [(o + 4 + a, b) for a, b in struct.iter_unpack("<2I", self.rest(o + 8, 8 * n))]
        else:
            n = struct.unpack_from("<I", self.rest(0, 4))[0] // 4
            u = struct.unpack_from("<%dI" % n, self.rest(0, 4 * n))
            self.table = [(a, b - a) for a, b in zip(u, u[1:])]

    def unpack(self, b, i):
        want = self.size if self.kind & 1 else min(65536, self.size - 65536 * i)
        if self.kind in (3, 4):
            out = b[1:] if b[0] & 15 == 15 else zlib.decompress(b)
        elif self.kind in (7, 8):
            out = b[1:] if b[0] == 6 else lzvn(b, want)
        elif self.kind in (11, 12):
            out = b[1:] if b[0] == 0xFF else lzfse(b, want)
        else:
            out = b[1:]
        if len(out) != want:
            raise ValueError("unpacked to %d of %d" % (len(out), want))
        return out

    def read(self, at, n):
        n = max(0, min(n, self.size - at))
        if not self.kind:
            return self.vol.stream(self.private, at, n)
        if not n:
            return b""
        if self.kind & 1:
            return self.unpack(self.rest(*self.table[0]), 0)[at:at + n]
        first, last = at >> 16, at + n - 1 >> 16
        need = [i for i in range(first, last + 1) if i not in self.kept]
        if len(self.kept) > 2000:
            self.kept.clear()
            need = range(first, last + 1)
        if need:
            a, z = self.table[need[0]][0], sum(self.table[need[-1]])
            b = self.rest(a, z - a)
            for i in need:
                o, l = self.table[i]
                self.kept[i] = self.unpack(b[o - a:o - a + l], i)
        return b"".join(self.kept[i] for i in range(first, last + 1))[at - (first << 16):][:n]


class Cache:
    """The dyld shared cache at PATH: single programs of it."""
    def __init__(self, vol, path):
        self.files = []
        folder, name = path.rsplit("/", 1)
        d = vol.dir(vol.find(folder)[0])
        for n in sorted(d):
            if n == name or n.startswith(name + ".") and not n.endswith((".map", ".symbols", ".atlas", ".dyldlinkedit")):
                f = File(vol, d[n][0])
                h = f.read(0, 0x400)
                at, count = struct.unpack_from("<2I", h, 16)
                maps = list(struct.iter_unpack("<3Q2I", f.read(at, 32 * count)))
                self.files.append((n, f, maps, h))
        self.vol = vol
        n, f, maps, h = next(x for x in self.files if x[0] == name)
        at, count = struct.unpack_from("<2I", h, 24)
        if not count:
            head = struct.unpack_from("<I", h, 16)[0]
            pairs = [struct.unpack_from("<2I", h, p) for p in range(0x180, min(head, 0x3F8), 4)]
            at, count = next(x for x in pairs if 1000 < x[1] < 6000 and head <= x[0] < 1 << 20 and not x[0] % 8)
        self.images = {}
        table = f.read(at, 32 * count)
        info = [struct.unpack_from("<3Q2I", table, 32 * i) for i in range(count)]
        low, high = min(i[3] for i in info), max(i[3] for i in info) + 1024
        text = f.read(low, high - low)
        for a, _, _, o, _ in info:
            self.images[text[o - low:text.index(b"\0", o - low)].decode()] = a

    def read(self, at, n):
        for name, f, maps, _ in self.files:
            for a, size, off, _, _ in maps:
                if a <= at < a + size:
                    return f.read(off + at - a, min(n, a + size - at))
        raise ValueError("outside the cache")

    def text(self, path):
        """The __TEXT segment of a program."""
        a = self.images[path]
        h = self.read(a, 32)
        n, l = struct.unpack_from("<2I", h, 16)
        c, p = self.read(a + 32, l), 0
        for _ in range(n):
            cmd, s = struct.unpack_from("<2I", c, p)
            if cmd == 0x19 and c[p + 8:p + 24].rstrip(b"\0") == b"__TEXT":
                return self.read(a, struct.unpack_from("<Q", c, p + 32)[0])
            p += s
