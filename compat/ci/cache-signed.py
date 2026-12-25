#!/usr/bin/env python3
"""cache-signed.py VERSION|ADDRESS cache.json: where in Apple's whole update the hashes of a library cache's signatures stand. Names and places only."""
import json, re, sys

from wholeupdate import entry, opened

z = opened(sys.argv[1] if sys.argv[1].startswith("https:") else entry(sys.argv[1])["update"])
parts = {n: bytes.fromhex(p["cdhash"]) for n, p in json.load(open(sys.argv[2]))["parts"].items()}
for i in z.infolist():
    if i.file_size and re.search(r"trustcache$|\.(plist|im4p|mtree|root_hash)$", i.filename) and i.file_size < 100 << 20:
        b = z.read(i)
        there = [n for n, h in parts.items() if h in b]
        if there or (i.filename.endswith("trustcache") and "Manifests" not in i.filename):
            print("%s, %d bytes: %d of %d" % (i.filename, i.file_size, len(there), len(parts)))
