#!/usr/bin/env python3
"""rules13.py IMAGES VERSION...: what each class of launch constraints demands in a version's kernel, as names and values."""
import json, plistlib, sys, tempfile
from facts import unwrap
from image import Image


def item(b, p, end):
    tag, n = b[p], b[p + 1]
    p += 2
    if n & 0x80:
        k = n & 0x7F
        if not 0 < k < 4:
            raise ValueError
        n, p = int.from_bytes(b[p:p + k], "big"), p + k
    if p + n > end:
        raise ValueError
    return tag, p, p + n


def words(b, p, end):
    out = []
    while p < end:
        tag, a, z = item(b, p, end)
        if tag & 0x20:
            out.append(words(b, a, z))
        elif tag == 0x0C:
            out.append(b[a:z].decode("ascii"))
        elif tag in (1, 2):
            out.append(int.from_bytes(b[a:z], "big") if tag == 2 else bool(b[a]))
        else:
            out.append("%#x: %d bytes" % (tag, z - a))
        p = z
    return out


def text(x):
    if not isinstance(x, list):
        return str(x)
    if len(x) == 2 and isinstance(x[0], str):
        return "%s: %s" % (x[0], text(x[1]))
    return "(" + ", ".join(map(text, x)) + ")" if len(x) != 1 else text(x[0])


im_list = json.load(open(sys.argv[1]))
for version in sys.argv[2:]:
    im = Image(next(e["url"] for e in im_list if e["version"] == version))
    man = next(i["Manifest"] for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap")
    with tempfile.TemporaryDirectory() as d:
        k = unwrap(im.file(man["KernelCache"]["Info"]["Path"]), d, "k").read_bytes()
    print("=====", version)
    p, seen = -1, {}
    while (p := k.find(b"\x0c\x04ccat", p + 1)) >= 0:
        for s in range(p - 1, p - 40, -1):
            if k[s] & 0x20 and k[s] not in (0x30,):
                try:
                    _, a, z = item(k, s, len(k))
                    if z > p + 60000 or z < p:
                        continue
                    whole = words(k, a, z)
                except (ValueError, UnicodeDecodeError, IndexError):
                    continue
                seen[s] = (z, text(whole))
    last = 0
    for s, (z, t) in sorted(seen.items()):
        if s >= last:
            print(hex(s), t[:900])
            last = z
