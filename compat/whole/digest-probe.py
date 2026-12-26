#!/usr/bin/env python3
"""digest-probe.py VERSION DIR: does digest.db, beside mtree.txt in the list that Apple signs, hold hashes of the files' contents? DIR is what whole-macos.py made."""
import collections, hashlib, importlib.util, json, os, sys, zipfile

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
spec = importlib.util.spec_from_file_location("whole", os.path.join(here, "whole-macos.py"))
whole = importlib.util.module_from_spec(spec); spec.loader.exec_module(whole)
from signed_list import signed_list

remote = whole.cache.Remote(whole.address(sys.argv[1]))
name, b = signed_list(whole.cache, zipfile.ZipFile(remote), remote)
at = 0
while at < len(b):
    size = int.from_bytes(b[at + 4:at + 6], "little")
    h, blobs = whole.header(b[at + 6:at + size])
    at += size
    n = sum(s for _, s in blobs)
    if h.get("PAT") == "digest.db":
        db = b[at:at + n]
        break
    at += n
files = json.load(open(sys.argv[2] + ".json"))["files"]
print("%d bytes for %d entries" % (len(db), len(files)))
for page in (0, 1, 2):
    print(page, db[page * 0x4000:page * 0x4000 + 160].hex())


def ways(data):
    blocks = -(-len(data) // 4096)
    padded = data.ljust(blocks * 4096, b"\0")
    yield "whole", hashlib.sha256(data).digest()
    yield "whole, to the end of its block", hashlib.sha256(padded).digest()
    for n in (1, 2, 4, 8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096):
        if n < blocks:
            yield "first %d blocks" % n, hashlib.sha256(padded[:n * 4096]).digest()


tried, places = collections.Counter(), []
seen = collections.Counter()
for path, f in sorted(files.items()):
    size = f[5]
    kind = "up to 4 KB" if size <= 4096 else "up to 128 KB" if size <= 131072 else "larger"
    if f[0] != "F" or not size or tried[kind] >= 60 or hash(path) % 7:
        continue
    tried[kind] += 1
    with open(os.path.join(sys.argv[2], path), "rb") as g:
        data = g.read(32 << 20)
    for way, digest in ways(data):
        place = db.find(digest)
        if place >= 0:
            seen[kind, way] += 1
            places.append((size, way, place))
print(dict(tried))
for k, n in seen.most_common():
    print(n, k)
for size, way, place in places[:6] + places[-6:]:
    print(size, way, hex(place), db[place - 48:place].hex(), "<hash>", db[place + 32:place + 64].hex())
