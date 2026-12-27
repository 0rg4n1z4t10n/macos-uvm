#!/usr/bin/env python3
"""intel.py BUILD: the Intel half of Virtualization.framework and its helper beside the Apple silicon half: names of entitlements, devices and kinds of settings, private classes, messages."""
import re, struct, sys
from apfs import Cache
from look import MACHINES, cryptex, volume

FRAME = "/System/Library/Frameworks/Virtualization.framework/Versions/A/"
HELPER = FRAME + "XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine"


def halves(b):
    if b[:4] != b"\xca\xfe\xba\xbe":
        return {"one": b}
    return {MACHINES.get(c, hex(c)): b[o:o + s] for c, _, o, s, _ in (struct.unpack_from(">5I", b, 8 + 20 * i) for i in range(struct.unpack_from(">I", b, 4)[0]))}


def strings(b):
    return {m.group().decode() for m in re.finditer(rb"[ -~]{4,300}", b)}


def kinds(t):
    return {"names": {x for x in t if re.match(r"com\.apple\.|platform-application|get-task", x)}, "types": {x for x in t if re.search(r"N\d+\w*|^\d+[A-Z]\w+", x) and re.search(r"[a-z]\d+[A-Z]\w+E?$|^\d+[A-Z]", x) and " " not in x},
            "messages": {x for x in t if " " in x and len(re.findall(r"[A-Za-z ]", x)) > 0.75 * len(x) and len(x) > 11}}


def tell(what, sets):
    a, b = (kinds(sets.get(x, set())) for x in ("x86_64", "arm64"))
    for k in a:
        print(what, k, "BOTH", sorted(a[k] & b[k]) if k == "names" else len(a[k] & b[k]))
        print(what, k, "INTEL", sorted(a[k] - b[k]))
        print(what, k, "ARM", sorted(b[k] - a[k]) if k != "messages" else len(b[k] - a[k]))


if __name__ == "__main__":
    e, im, v = volume(sys.argv[1])
    print("##", e["version"], e["build"])
    tell("helper", {a: strings(p) for a, p in halves(v.open(HELPER)).items()})
    for p, o, k in v.walk(FRAME):
        if k == 8 and re.search(r"\.(entitlements|sb|plist|xpc/.*/MacOS/[^/]+)$|/Resources/[^/]+$|/MacOS/", p):
            print("file", p[len(FRAME):], v.size(o))
    try:
        v.find("/System/Library/dyld/dyld_shared_cache_x86_64")
    except FileNotFoundError:
        v = cryptex(im)
    d = "/System/Library/dyld"
    names = sorted(v.dir(v.find(d)[0]))
    print("caches", [n for n in names if "." not in n])
    sets = {}
    for arch in ("x86_64", "arm64e"):
        if "dyld_shared_cache_" + arch in names:
            c = Cache(v, d + "/dyld_shared_cache_" + arch)
            sets[arch[:6].rstrip("e")] = strings(c.text(next(p for p in c.images if p.endswith("/Virtualization"))))
    tell("framework", sets)
    a, b = ({x for x in sets.get(k, ()) if re.fullmatch(r"_?VZ[A-Za-z0-9_]+", x)} for k in ("x86_64", "arm64"))
    print("framework classes INTEL", sorted(a - b))
    print("framework classes ARM", sorted(b - a))
    print("framework classes BOTH", sorted(a & b))
    print("read", im.read >> 20, "MB")
