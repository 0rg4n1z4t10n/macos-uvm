#!/usr/bin/env python3
"""rules13.py IMAGES VERSION...: what each class of launch constraints demands in a version's kernel, as names and values."""
import json, plistlib, re, sys, tempfile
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


WORDS = ("on-system-volume", "is-init-proc", "launch-type", "on-authorized-authapfs-volume", "validation-category", "is-sip-protected")
im_list = json.load(open(sys.argv[1]))
for version in sys.argv[2:]:
    im = Image(next(e["url"] for e in im_list if e["version"] == version))
    man = next(i["Manifest"] for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap")
    with tempfile.TemporaryDirectory() as d:
        k = unwrap(im.file(man["KernelCache"]["Info"]["Path"]), d, "k").read_bytes()
    print("=====", version)
    p, seen, marks = -1, {}, [m.start() for w in WORDS for m in re.finditer(re.escape(bytes([0x0C, len(w)]) + w.encode()), k)]
    print(len(marks), "marked words;", {w: k.count(w.encode()) for w in WORDS})
    for p in marks:
        for s in range(p - 1, max(p - 1500, 0), -1):
            if k[s] & 0x20 and k[s] & 0x1F in (0x10, 0x11):
                try:
                    _, a, z = item(k, s, len(k))
                    if z > p + 4000 or z < p:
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
