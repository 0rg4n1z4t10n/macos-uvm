#!/usr/bin/env python3
"""ipsw_part.py URL [OUT [N]]: list what a restore image on Apple's server holds,
and with OUT fetch its largest file, the system volume, or the Nth after it. From
macOS 13 on the next one (1) is the disk image with the library cache."""
import struct, sys, zlib
from inventory_api import get

url = sys.argv[1]
UA = {"User-Agent": "Mozilla/5.0"}


def part(a, n):
    with get(url, dict(UA, Range="bytes=%d-%d" % (a, a + n - 1))) as r:
        return r.read()


with get(url, UA, method="HEAD") as r:
    total = int(r.headers["Content-Length"])
tail = part(total - 70000, 70000)
i = tail.rfind(b"PK\x05\x06")
size, at = struct.unpack_from("<2I", tail, i + 12)
j = tail.rfind(b"PK\x06\x06")
if j >= 0:
    size, at = struct.unpack_from("<2Q", tail, j + 40)
d, files, p = part(at, size), [], 0
while d[p:p + 4] == b"PK\x01\x02":
    method, = struct.unpack_from("<H", d, p + 10)
    csize, usize, n, x, c = struct.unpack_from("<2I3H", d, p + 20)
    off, = struct.unpack_from("<I", d, p + 42)
    name, extra = d[p + 46:p + 46 + n].decode(), d[p + 46 + n:p + 46 + n + x]
    q = 0
    while q + 4 <= len(extra):
        k, l = struct.unpack_from("<2H", extra, q)
        if k == 1:
            v = list(struct.unpack_from("<%dQ" % (l // 8), extra, q + 4))
            usize = v.pop(0) if usize == 0xFFFFFFFF else usize
            csize = v.pop(0) if csize == 0xFFFFFFFF else csize
            off = v.pop(0) if off == 0xFFFFFFFF else off
        q += 4 + l
    files.append((usize, csize, method, off, name))
    p += 46 + n + x + c
for f in sorted(files, reverse=True)[:12]:
    print("%12d %12d %d %s" % (f[0], f[1], f[2], f[4]))
if len(sys.argv) > 2:
    usize, csize, method, off, name = sorted(files, reverse=True)[int(sys.argv[3]) if len(sys.argv) > 3 else 0]
    h = part(off, 30)
    a = off + 30 + sum(struct.unpack_from("<2H", h, 26))
    z = zlib.decompressobj(-15) if method == 8 else None
    done = 0
    with get(url, dict(UA, Range="bytes=%d-%d" % (a, a + csize - 1)), timeout=300) as r, open(sys.argv[2], "wb") as o:
        while b := r.read(1 << 22):
            o.write(z.decompress(b) if z else b)
            done += len(b)
    print("fetched", name, done, "of", csize)
