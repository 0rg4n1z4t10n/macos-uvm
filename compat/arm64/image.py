"""Reads single files out of a restore image or whole update on Apple's server."""
import struct, zlib
from images import get


class Image:
    def __init__(self, url):
        self.url, self.read = url, 0
        with get(url, "HEAD") as r:
            size = int(r.headers["Content-Length"])
        tail = self.part(size - 70000, 70000)
        i = tail.rfind(b"PK\x05\x06")
        n, at = struct.unpack_from("<2I", tail, i + 12)
        j = tail.rfind(b"PK\x06\x06")
        if j >= 0:
            n, at = struct.unpack_from("<2Q", tail, j + 40)
        d, p, self.files = self.part(at, n), 0, {}
        while d[p:p + 4] == b"PK\x01\x02":
            method, = struct.unpack_from("<H", d, p + 10)
            v = list(struct.unpack_from("<2I", d, p + 20)) + list(struct.unpack_from("<I", d, p + 42))
            nl, xl, cl = struct.unpack_from("<3H", d, p + 28)
            extra, q = d[p + 46 + nl:p + 46 + nl + xl], 0
            while q + 4 <= len(extra):
                k, l = struct.unpack_from("<2H", extra, q)
                if k == 1:
                    big = list(struct.unpack_from("<%dQ" % (l // 8), extra, q + 4))
                    for f in (1, 0, 2):
                        if v[f] == 0xFFFFFFFF and big:
                            v[f] = big.pop(0)
                q += 4 + l
            self.files[d[p + 46:p + 46 + nl].decode("utf-8", "replace")] = (method, *v)
            p += 46 + nl + xl + cl
        self.under = min((n for n in self.files if n.endswith("BuildManifest.plist")), key=len)[:-19]

    def size(self, name):
        return self.files.get(self.under + name, (0, 0, 0))[2]

    def part(self, at, n):
        with get(self.url, headers={"Range": "bytes=%d-%d" % (at, at + n - 1)}) as r:
            b = r.read()
        if len(b) != n:
            raise ValueError("a short answer")
        self.read += n
        return b

    def file(self, name):
        method, packed, size, at = self.files[self.under + name]
        h = self.part(at, 30)
        b = self.part(at + 30 + sum(struct.unpack_from("<2H", h, 26)), packed)
        return zlib.decompress(b, -15) if method == 8 else b
