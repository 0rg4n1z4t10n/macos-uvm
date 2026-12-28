#!/usr/bin/env python3
"""slices11.py BUILD PATTERN: for which processors the programs of the drivers whose folder fits PATTERN are built, what each part needs and matches. Names and sizes only."""
import plistlib, re, struct, sys
from look import volume
v = volume(sys.argv[1])[2]
E, KINDS = "/System/Library/Extensions", {0x01000007: "x86_64", 0x0100000C: "arm64"}


def libraries(b):
    p, out = 32, []
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c & 0xFF in (0xC, 0x18) and c != 0x18000018 + 1:
            q = p + struct.unpack_from("<I", b, p + 8)[0]
            out.append(b[q:b.index(b"\0", q)].decode().split("/")[-1])
        p += s
    return out


print("##", sys.argv[1])
for d in sorted(v.dir(v.find(E)[0])):
    if not re.search(sys.argv[2], d):
        continue
    top = E + "/" + d + "/Contents"
    i = plistlib.loads(v.open(top + "/Info.plist"))
    print(" ", d, i.get("CFBundleVersion"), {k: {a: b for a, b in p.items() if a[:2] in ("IO", "Me")} for k, p in i.items() if k.startswith("IOKitPers") for k, p in p.items()})
    for n in v.dir(v.find(top)[0]):
        if n not in ("MacOS",):
            continue
        for f in v.dir(v.find(top + "/MacOS")[0]):
            b = v.open(top + "/MacOS/" + f)
            if b[:4] == b"\xca\xfe\xba\xbe":
                for k in range(struct.unpack_from(">I", b, 4)[0]):
                    c, s, at, size, _ = struct.unpack_from(">5I", b, 8 + 20 * k)
                    print("    ", f, KINDS.get(c, hex(c)) + ("e" if c == 0x0100000C and s & 255 == 2 else ""), size, libraries(b[at:at + size]))
            else:
                print("    ", f, KINDS.get(struct.unpack_from("<I", b, 4)[0]), len(b), libraries(b))
    if "Resources" in v.dir(v.find(top)[0]):
        print("     Resources", sorted(v.dir(v.find(top + "/Resources")[0]))[:20])
