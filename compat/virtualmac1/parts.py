#!/usr/bin/env python3
"""parts.py LIST BUILD...: the start-up parts for virtual Macs in a restore image or whole update: what the device trees say, where two boards' trees differ, and which names of virtual Macs stand in the boot loaders and kernels."""
import json, re, struct, sys
from apfs import lzfse
from image import Image
from names_re import names as named


def der(b, p=0):
    n, p = b[p + 1], p + 2
    if n & 0x80:
        c = n & 0x7F
        n, p = int.from_bytes(b[p:p + c], "big"), p + c
    return b[p:p + n], p + n


def im4p(b):
    if b[:1] != b"\x30":
        return b, ""
    b, p, v = der(b)[0], 0, []
    while p < len(b) and len(v) < 5:
        x, p = der(b, p)
        v.append(x)
    d = v[3]
    if d[:4] in (b"bvx2", b"bvxn", b"bvx1", b"bvx-"):
        d = lzfse(d, 1 << 28 if len(d) > 1 << 22 else 1 << 25)
    return d, v[1].decode() + " " + v[2].decode("latin-1")


def value(v):
    if not v:
        return ""
    t = v.rstrip(b"\0")
    if t and all(32 <= c < 127 or c == 0 for c in t) and len(t) > 1:
        return ",".join(x.decode() for x in t.split(b"\0"))[:200]
    if len(v) % 4 == 0 and len(v) <= 64:
        return " ".join(hex(x) for x in struct.unpack("<%dI" % (len(v) // 4), v))
    return "%d bytes" % len(v)


def tree(b):
    out = {}

    def node(p, path):
        n, kids = struct.unpack_from("<2I", b, p)
        p, props = p + 8, {}
        for _ in range(n):
            k, l = b[p:p + 32].split(b"\0")[0].decode("latin-1"), struct.unpack_from("<I", b, p + 32)[0]
            props[k + ("*" if l >> 31 else "")] = value(b[p + 36:p + 36 + (l & 0x7FFFFFFF)])
            p += 36 + ((l & 0x7FFFFFFF) + 3 & ~3)
        path += "/" + props.get("name", "?")
        out.update({path + ":" + k: v for k, v in props.items()})
        for _ in range(kids):
            p = node(p, path)
        return p
    node(0, "")
    return out


def main():
    for build in sys.argv[2:]:
        e = next(e for e in json.load(open(sys.argv[1])) if e["build"] == build)
        im = Image(e["url"])
        names = {f[len(im.under):]: f for f in im.files if re.search(r"vma|vmac|vmapple", f, re.I)}
        print("##", e["version"], build, sorted((f, im.files[g][2]) for f, g in names.items()))
        trees = {}
        for f in sorted(names):
            if im.files[names[f]][2] > 60 << 20 or f.endswith("im4m"):
                continue
            try:
                d, tag = im4p(im.file(f))
            except Exception as x:
                print(f, repr(x)[:100])
                continue
            if "DeviceTree" in f:
                trees[f] = tree(d)
                print("tree", f, tag, len(trees[f]))
            else:
                print(f, tag, len(d), sorted(named(d))[:80])
        ts = sorted(trees)
        if len(ts) == 2:
            a, b = trees[ts[0]], trees[ts[1]]
            for k in sorted(a.keys() | b.keys()):
                if a.get(k) != b.get(k):
                    print("differs", k, "|", a.get(k), "|", b.get(k))
        for t in ts[:1]:
            for k, v in trees[t].items():
                if re.search(r":(compatible|model|name|target-type|product-\w+|board-id|chip-id|reg|platform-name|device_type|role|.*-sub-?type|.*family.*|security-domain|minimum.*)\*?$", k):
                    print("has", k, "|", v)
        print("read", im.read >> 20, "MB")


if __name__ == "__main__":
    main()
