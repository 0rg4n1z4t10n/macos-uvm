#!/usr/bin/env python3
"""subset11.py BUILD...: is recovery's library cache a part of the full one? Libraries only in recovery's, and shared ones of another build (UUID). Names and counts only."""
import os, struct, subprocess, sys, tempfile, plistlib
import look


def table(read):
    at, n = struct.unpack("<2Q", read(136, 16))
    d = read(at, 32 * n)
    out = {}
    for i in range(n):
        size, name = struct.unpack_from("<2I", d, 32 * i + 24)
        b = b""
        while b"\0" not in b:
            b += read(name + len(b), 256)
        out[b[:b.index(b"\0")].decode()] = d[32 * i:32 * i + 16], size
    return out


def parts(vol):
    from apfs import File
    names = [f + "/dyld_shared_cache_arm64e" for f in ("/System/Library/dyld", "/System/Library/Caches/com.apple.dyld", "/System/Cryptexes/OS/System/Library/dyld", "/System/Cryptexes/OS/System/Library/Caches/com.apple.dyld")]
    for n in names:
        try:
            f = File(vol, vol.find(n)[0])
        except (FileNotFoundError, KeyError):
            continue
        got = {}
        def read(at, n, f=f):
            out = b""
            for i in range(at >> 20, (at + n - 1 >> 20) + 1):
                if i not in got: got[i] = f.read(i << 20, min(1 << 20, f.size - (i << 20)))
                out += got[i]
            return out[at & (1 << 20) - 1:][:n]
        return n, table(read)


def unpacked(im):
    """13.0 to 14: the disk with the cache lies compressed in the image. It's unpacked to a file."""
    import zlib
    from apfs import Disk, Volume
    p = next(p for p in (i["Manifest"].get("Cryptex1,SystemOS", {}).get("Info", {}).get("Path") for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]) if p)
    _, packed, size, at = im.files[im.under + p]
    h = im.part(at, 30); at += 30 + sum(struct.unpack_from("<2H", h, 26)); z = zlib.decompressobj(-15)
    f = tempfile.TemporaryFile()
    for i in range(0, packed, 1 << 26):
        f.write(z.decompress(im.part(at + i, min(1 << 26, packed - i))))
    f.write(z.flush()); assert f.tell() == size
    return Volume(Disk(lambda a, n: (f.seek(a), f.read(n))[1], 0, size))


for build in sys.argv[1:]:
    e, im, v = look.volume(build)
    full = parts(v)
    if not full:
        c = look.cryptex(im) or unpacked(im); full = c and parts(c)
    from base11 import recovery
    small = table(recovery(im)[0].read)
    if not full:
        print("##", e["version"], build, "no full cache found"); continue
    full = full[1]
    only = {n: s for n, (_, s) in small.items() if n not in full}; other = {n: (s, full[n][1]) for n, (u, s) in small.items() if n in full and full[n][0] != u}
    print("##", e["version"], build, "full", len(full), "recovery", len(small), "same", len(small) - len(only) - len(other), "| only in recovery", len(only), sorted("%s %d KB" % (n, s // 1000) for n, s in only.items())[:20], "| another build", len(other), sorted("%s %d/%d KB" % (n, a // 1000, b // 1000) for n, (a, b) in other.items())[:20], flush=True)
