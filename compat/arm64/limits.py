#!/usr/bin/env python3
"""limits.py IMAGES VERSION FOLDER PROGRAM...: in which class of launch constraints Apple's list of trusted code puts the programs, which lie in FOLDER, and how many programs each class has. Numbers only."""
import collections, hashlib, json, pathlib, plistlib, struct, sys, tempfile
from facts import unwrap
from image import Image


def hashes(b):
    out = []
    starts = [0]
    if b[:4] == b"\xca\xfe\xba\xbe":
        starts = [struct.unpack_from(">5I", b, 8 + 20 * i)[2] for i in range(struct.unpack_from(">I", b, 4)[0])]
    for at in starts:
        p = at + 32
        for _ in range(struct.unpack_from("<I", b, at + 16)[0]):
            c, s = struct.unpack_from("<2I", b, p)
            if c == 0x1D:
                o = at + struct.unpack_from("<I", b, p + 8)[0]
                for i in range(struct.unpack_from(">I", b, o + 8)[0]):
                    d = o + struct.unpack_from(">2I", b, o + 12 + 8 * i)[1]
                    magic, n = struct.unpack_from(">2I", b, d)
                    if magic == 0xFADE0C02 and b[d + 37] in (1, 2):
                        out.append((hashlib.sha256 if b[d + 37] == 2 else hashlib.sha1)(b[d:d + n]).digest()[:20])
            p += s
    return out


im = Image(next(e["url"] for e in json.load(open(sys.argv[1])) if e["version"] == sys.argv[2]))
man = next(i["Manifest"] for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap")
with tempfile.TemporaryDirectory() as d:
    t = unwrap(im.file(man["Ap,BaseSystemTrustCache"]["Info"]["Path"]), d, "t").read_bytes()
version, n = struct.unpack_from("<I", t)[0], struct.unpack_from("<I", t, 20)[0]
size = 22 if version == 1 else 24
entries = {t[24 + size * i:44 + size * i]: t[24 + size * i + 20:24 + size * (i + 1)] for i in range(n)}
print("list of form", version, n, "programs; class: how many", dict(collections.Counter(e[2] if version == 2 else -1 for e in entries.values())))
for p in sys.argv[4:]:
    for f in pathlib.Path(sys.argv[3]).rglob(p.rsplit("/", 1)[1]):
        if f.is_file() and str(f).endswith("/" + p):
            print(p, [("flags %#x class %d" % (entries[h][1], entries[h][2] if version == 2 else -1)) for h in hashes(f.read_bytes()) if h in entries] or "not in the list")
