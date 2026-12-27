#!/usr/bin/env python3
"""tree11.py BUILD NAME REGEX: the nodes of a device tree in a restore image whose path matches, with their values: texts as they are, numbers as numbers."""
import json, re, struct, sys, tempfile
from facts import unwrap
from image import Image


def show(v):
    t = v.rstrip(b"\0")
    if t and all(32 <= c < 127 or c == 0 for c in t):
        return t.replace(b"\0", b"|").decode()
    if len(v) % 4 == 0 and len(v) <= 160:
        return " ".join("%x" % x for x in struct.unpack("<%dI" % (len(v) // 4), v))
    return "%d bytes" % len(v)


def walk(b, p, path, want):
    n, kids = struct.unpack_from("<2I", b, p)
    p, props = p + 8, {}
    for _ in range(n):
        k = b[p:p + 32].split(b"\0")[0].decode("latin-1")
        l = struct.unpack_from("<I", b, p + 32)[0] & 0x7FFFFFFF
        props[k] = b[p + 36:p + 36 + l]
        p += 36 + (l + 3 & ~3)
    path += "/" + props["name"].split(b"\0")[0].decode()
    if want.search(path):
        print(path, "{" + "; ".join("%s=%s" % (k, show(v)) for k, v in props.items() if k != "name") + "}")
    for _ in range(kids):
        p = walk(b, p, path, want)
    return p


e = next(e for e in json.load(open("compat/arm64/images.json")) if e["build"] == sys.argv[1])
im = Image(e["url"])
f = next(f for f in im.files if f.endswith("DeviceTree.%s.im4p" % sys.argv[2]))
with tempfile.TemporaryDirectory() as d:
    print("##", e["version"], e["build"], f)
    walk(unwrap(im.file(f), d, "tree").read_bytes(), 0, "", re.compile(sys.argv[3]))
