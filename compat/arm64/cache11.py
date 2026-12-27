#!/usr/bin/env python3
"""cache11.py VERSION LIBRARY OUT: where the full system of a macOS 11 that comes as a whole update keeps a library that recovery lacks: which part of the update holds the arm64e library cache, how big it is, and which bytes of it the
library takes. Names, places and sizes only."""
import mmap, os, re, struct, sys, zipfile
from update11 import whole

CACHE = "System/Library/dyld/dyld_shared_cache_arm64e"
version, library, out = sys.argv[1:]
url = whole.address(version)
remote = whole.cache.Remote(url)
z = zipfile.ZipFile(remote)
names = [n for n in z.namelist() if re.search(r"payloadv2/(payload|.*cache.*)", n)]
print([n for n in names if not re.search(r"payload\.\d+$", n)][:20])
names = [n for n in names if re.search(r"payload\.\d+$", n)]
from concurrent.futures import ThreadPoolExecutor
with ThreadPoolExecutor(16) as many:
    first = list(many.map(lambda n: whole.first_name(z, remote, n), names))
hold = [(n, f, z.getinfo(n).file_size) for n, f in zip(names, first) if "dyld" in f]
print(hold)
whole.OTHERS, whole.SMALL = re.compile("nothing$"), re.compile(re.escape(CACHE) + r"$")
os.makedirs(out)
for n, f, _ in hold:
    if f <= CACHE and f.startswith(CACHE[:20]) or f == CACHE:
        got = [(t[0], t[6]) for t in whole.unpack((url, n, out, True, True, False))[1]]
        print(n, got)
path = os.path.join(out, CACHE)
held = open(path, "rb")
b = mmap.mmap(held.fileno(), 0, access=mmap.ACCESS_READ)
print(b[:16], "%.0f MB" % (len(b) / 1e6))
at, count = struct.unpack_from("<2I", b, 16)
maps = [struct.unpack_from("<3Q2I", b, at + 32 * i) for i in range(count)]
print("mappings", [(hex(a), "%.0f MB" % (s / 1e6), hex(o), p) for a, s, o, p, _ in maps])
place = lambda va: next(o + va - a for a, s, o, _, _ in maps if a <= va < a + s)
at, count = struct.unpack_from("<2I", b, 24)
if not count:
    at, count = struct.unpack_from("<2Q", b, 0x1C0)
images = {}
for i in range(count):
    va, _, _, name, _ = struct.unpack_from("<3Q2I", b, at + 32 * i)
    images[b[name:b.find(b"\0", name)].decode()] = va
print(count, "libraries")
have = [i for i in images if library in i]
for i in have:
    p = place(images[i])
    q, total = p + 32, 0
    for _ in range(struct.unpack_from("<I", b, p + 16)[0]):
        c, s = struct.unpack_from("<2I", b, q)
        if c == 0x19:
            name, va, size, off, fsize = struct.unpack_from("<16s4Q", b, q + 8)
            print("  ", name.rstrip(b"\0").decode(), "%.0f KB at %#x" % (size / 1e3, off))
        if c & 0x7FFFFFFF in (0xC, 0x18, 0x1F):
            r = q + struct.unpack_from("<I", b, q + 8)[0]
            print("   needs", b[r:b.find(b"\0", r)].decode())
        q += s
print(have)
