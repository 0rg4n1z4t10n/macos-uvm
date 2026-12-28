#!/usr/bin/env python3
"""signed11.py BUILD LIFT.SO OUT: how much of the full library cache old/lift.c reads for the two libraries that Metal needs, and whether each of those pages is what Apple signed: page -> the cache's list of page checksums -> that list's own checksum -> the trust list in Apple's restore image."""
import ctypes, hashlib, os, plistlib, struct, sys
import look
from lifted import READ, lib11

BOTH = ["/System/Library/Extensions/AppleParavirtGPUMetal.bundle/Contents/Resources/libAppleParavirtCompilerPlugin.dylib", "/System/Library/PrivateFrameworks/MetalSerializer.framework/Versions/A/MetalSerializer"]
e, im, v = look.volume(sys.argv[1])
held = lib11["Held"](v, "/System/Library/dyld/dyld_shared_cache_arm64e")
at, size = struct.unpack("<2Q", held.read(40, 16))
sign = held.read(at, size or held.f.size - at)
assert sign[:4] == bytes.fromhex("fade0cc0")
lists = {}
for i in range(struct.unpack_from(">I", sign, 8)[0]):
    kind, o = struct.unpack_from(">2I", sign, 12 + 8 * i)
    n = struct.unpack_from(">I", sign, o + 4)[0]
    if sign[o:o + 4] == bytes.fromhex("fade0c02"):
        lists[kind] = sign[o:o + n]
    elif kind == 0x10000:
        print("  a signature of Apple's own beside it:", n, "bytes")
where = {i["Manifest"]["StaticTrustCache"]["Info"]["Path"] for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if "StaticTrustCache" in i["Manifest"]}
trusted = [im.file(n) for n in im.files if any(n.endswith(p.split("/")[-1]) for p in where)]
best = None
for kind, d in lists.items():
    h = hashlib.new({1: "sha1", 2: "sha256"}[d[37]], d).digest()[:20]
    print("  list", hex(kind), "checksums of", d[37], "pages of", 1 << d[39], "in Apple's trust list:", any(h in t for t in trusted))
    if d[37] == 2 and any(h in t for t in trusted): best = d
touched, read = set(), 0
def reader(_, a, to, n):
    global read
    read += n; touched.update(range(a >> 12, (a + n - 1 >> 12) + 1)); ctypes.memmove(to, held.read(a, n), n); return True
c = ctypes.CDLL(sys.argv[2]); c.lift.restype = ctypes.c_bool; call = READ(reader)
for p in BOTH:
    h, why, out = (ctypes.c_uint8 * 20)(), ctypes.create_string_buffer(200), os.path.join(sys.argv[3], sys.argv[1] + "-" + os.path.basename(p))
    ok = c.lift(call, None, p.encode(), out.encode(), h, why)
    b = open(out, "rb").read() if ok else b""
    print("  ", os.path.basename(p), ok, len(b), "sha256", hashlib.sha256(b).hexdigest(), "for the trust list", bytes(h).hex())
wide = lambda s: len({i << 12 >> s for i in touched}) << s
print("  read: %.1f MB in whole pages of 4 KB, %.1f MB in pages of 16 KB, %.1f MB in pieces of 256 KB, %.1f MB in pieces of 1 MB" % tuple(wide(s) / 1e6 for s in (12, 14, 18, 20)))
if best:
    first, _, _, pages, end = struct.unpack_from(">5I", best, 16); s = best[39]; bad = 0; todo = {i << 12 >> s for i in touched}
    for i in todo:
        b = held.read(i << s, min(1 << s, end - (i << s))); bad += hashlib.sha256(b).digest() != best[first + 32 * i:first + 32 * i + 32]
    print("  ", e["version"], sys.argv[1], "pages checked against Apple's list:", len(todo), "wrong:", bad, "| the list itself:", len(best), "bytes")
