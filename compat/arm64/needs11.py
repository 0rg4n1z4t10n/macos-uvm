#!/usr/bin/env python3
"""needs11.py VERSION FILE DISK: the libraries that the arm64e program FILE of a whole update needs, and whether the update's DISK, a recovery system, has them. Names only."""
import mmap, os, struct, subprocess, sys, zipfile
from update11 import whole


def libraries(b):
    if b[:4] == b"\xca\xfe\xba\xbe":
        for i in range(struct.unpack_from(">I", b, 4)[0]):
            cpu, _, at, size, _ = struct.unpack_from(">5I", b, 8 + 20 * i)
            if cpu == 0x100000C:
                b = b[at:at + size]
                break
    p = 32
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c & 0x7FFFFFFF in (0xC, 0x18, 0x1F):
            at = p + struct.unpack_from("<I", b, p + 8)[0]
            yield b[at:b.index(b"\0", at)].decode(), "weak" if c & 0x7FFFFFFF == 0x18 else ""
        p += s


version, file, disk = sys.argv[1:]
needed = list(libraries(open(file, "rb").read()))
z = zipfile.ZipFile(whole.cache.Remote(whole.address(version)))
name = next(n for n in z.namelist() if n.endswith("/" + disk))
os.makedirs("/tmp/rec", exist_ok=True)
with z.open(name) as f, open("/tmp/rec/disk.dmg", "wb") as to:
    while b := f.read(1 << 24):
        to.write(b)
run = lambda *a: subprocess.run(a, capture_output=True, text=True)
print(run("7z", "x", "-y", "-o/tmp/rec/x", "/tmp/rec/disk.dmg").stdout[-300:])
hfs = [os.path.join(d, f) for d, _, fs in os.walk("/tmp/rec/x") for f in fs if f.endswith((".hfs", ".img"))]
if hfs:
    print(run("7z", "x", "-y", "-o/tmp/rec/y", hfs[0], "-r", "dyld_shared_cache_arm64e*").stdout[-300:])
found = [os.path.join(d, f) for d, _, fs in os.walk("/tmp/rec") for f in fs if f.startswith("dyld_shared_cache_arm64e") and not f.endswith(".map")]
print([(os.path.basename(f), os.path.getsize(f)) for f in found])
caches = [mmap.mmap(open(f, "rb").fileno(), 0, access=mmap.ACCESS_READ) for f in found]
for lib, how in needed:
    print("there  " if any(c.find(lib.encode() + b"\0", 0, 1 << 24) >= 0 for c in caches) else "MISSING", lib, how)
