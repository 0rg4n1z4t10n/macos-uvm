#!/usr/bin/env python3
"""check11.py VERSION PLAN OTHER LIST: reads a plan of pieces11.py as uvm-fetch-old does, each piece alone out of Apple's update, and checks every file's hash. Then says in what the plan's files differ from OTHER's, another version's plan, and which drivers of LIST have none."""
import hashlib, lzma, struct, sys, zipfile
from update11 import whole
from image import Image

version, plan, other, drivers = sys.argv[1:]
url = whole.address(version)
z, im, begins, pieces, good = zipfile.ZipFile(whole.cache.Remote(url)), Image(url), {}, [], set()
for l in open(plan):
    w = l.split()
    if w[0] == "piece":
        n = "AssetData/payloadv2/" + w[2]
        if n not in begins:
            at = z.getinfo(n).header_offset
            begins[n] = at + 30 + sum(struct.unpack_from("<2H", im.part(at, 30), 26))
        d = im.part(begins[n] + int(w[3]), int(w[4]))
        d = d if len(d) == int(w[5]) else lzma.decompress(d)
        assert len(d) == int(w[5]) and int(w[1]) == len(pieces), l
        pieces.append(d)
    elif w[0] == "file":
        path, (i, at, size), sha = " ".join(w[1:-4]), map(int, w[-4:-1]), w[-1]
        d = b""
        while len(d) < size:
            d += pieces[i][at:at + size - len(d)]
            i, at = i + 1, 0
        assert hashlib.sha256(d).hexdigest() == sha, path
        good.add(path)
print("the plan holds: %d files, %d MB read" % (len(good), im.read >> 20))
known = {" ".join(l.split()[1:-4]) for l in open(other) if l.startswith("file")}
print("only here:", sorted(good - known), "missing here:", sorted(known - good))
have = {p.removeprefix("System/Library/Extensions/").rpartition(".kext/")[0] + ".kext" for p in good}
print("drivers without a file:", [d for d in (l.split()[1] for l in open(drivers)) if d not in have])
assert "System/Library/Kernels/kernel.release.t8020" in good
