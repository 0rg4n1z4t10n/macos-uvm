#!/usr/bin/env python3
"""recovery.py IMAGES VERSION OUT: a version's recovery disk for a virtual Mac. From Apple's restore image where that isn't encrypted (up to 14), else from the whole update, which has it plain:
there it is a patch to nothing, as compat/ci/base-from-zip.py describes it for Intel."""
import json, lzma, hashlib, plistlib, struct, sys
from concurrent.futures import ThreadPoolExecutor
from image import Image


def unpack(b):
    magic, _, size, control, rest, sha1 = struct.unpack_from("<8s4Q20s", b)
    if magic != b"BXDIFF50" or control or rest != len(b) - 60 or b[60:64] != b"pbzx":
        sys.exit("a patch of another kind")
    p, pieces = 72, []
    while p < len(b):
        n, packed = struct.unpack_from(">2Q", b, p)
        pieces.append((p + 16, packed))
        p += 16 + packed
    v = memoryview(b)
    with ThreadPoolExecutor(4) as pool:
        out = b"".join(pool.map(lambda x: lzma.decompress(v[x[0]:x[0] + x[1]]) if v[x[0]:x[0] + 6] == b"\xfd7zXZ\0" else bytes(v[x[0]:x[0] + x[1]]), pieces))
    if len(out) != size or hashlib.sha1(out).digest() != sha1:
        sys.exit("not what the patch says")
    return out


for e in (e for e in json.load(open(sys.argv[1])) if e["version"] == sys.argv[2]):
    im = Image(e["url"])
    man = [i for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap" and "BaseSystem" in i["Manifest"]]
    if not man:
        continue
    name = sorted(man, key=lambda i: i["Info"].get("RestoreBehavior") != "Erase")[0]["Manifest"]["BaseSystem"]["Info"]["Path"]
    if im.under + name not in im.files:
        name = next(n for n in im.files if n.endswith("arm64eBaseSystem.dmg"))
        im.under = ""
    elif name.endswith(".aea"):
        continue
    b = im.file(name)
    told = len(b)
    if b[:8] == b"BXDIFF50":
        b = unpack(b)
    open(sys.argv[3], "wb").write(b)
    print(e["version"], e["build"], name.rsplit("/", 1)[-1], told, "bytes,", len(b), "unpacked, a disk image" if b[-512:-508] == b"koly" else "something else")
    break
else:
    sys.exit("no plain recovery disk")
