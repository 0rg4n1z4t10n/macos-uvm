#!/usr/bin/env python3
"""small11.py PATTERN: Apple's software update catalogs for macOS 11, without the installers of whole systems: each kind of package with its newest version and size, and which of them hold a file whose path fits PATTERN, by the package's own list. Names, sizes and versions only."""
import gzip, plistlib, re, struct, sys, urllib.request, zlib
from collections import defaultdict
import xml.etree.ElementTree as ET

def get(u, a=None, b=None):
    r = urllib.request.Request(u, headers={"Range": "bytes=%d-%d" % (a, b)} if a is not None else {})
    return urllib.request.urlopen(r, timeout=60).read()

products = {}
for tail in ("index-11-10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog", "index-11seed-11-10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog"):
    try:
        products.update(plistlib.loads(get("https://swscan.apple.com/content/catalogs/others/" + tail))["Products"])
    except Exception as x:
        print("  ", tail[:16], x)
kinds = defaultdict(list)
for k, p in products.items():
    for q in p.get("Packages", []):
        n = q["URL"].split("/")[-1]
        if str(p.get("PostDate"))[:4] >= "2020" and n.endswith(".pkg") and not n.startswith(("InstallAssistant", "InstallInfo", "MajorOSInfo")): kinds[re.sub(r"[-_.]?\d[\d._-]*", "", n)].append((str(p["PostDate"])[:10], q["Size"], q["URL"]))
print(len(products), "products,", len(kinds), "kinds of packages since 2020")
want = re.compile(sys.argv[1]); hits = 0; looked = 0
def names(u):
    h = get(u, 0, 27); assert h[:4] == b"xar!"
    size, _, _, z, _, _ = struct.unpack(">HHQQQI", h[4:]) if False else (struct.unpack(">H", h[4:6])[0], 0, 0, struct.unpack(">Q", h[8:16])[0], 0, 0)
    toc = ET.fromstring(zlib.decompress(get(u, size, size + z - 1)))
    for f in toc.iter("file"):
        if (f.findtext("name") or "") == "Bom":
            d = f.find("data"); at = size + z + int(d.findtext("offset")); b = get(u, at, at + int(d.findtext("length")) - 1)
            enc = d.find("encoding").get("style")
            yield zlib.decompress(b) if "gzip" in enc else __import__("bz2").decompress(b) if "bzip2" in enc else b
for kind, all_ in sorted(kinds.items(), key=lambda x: -max(s for _, s, _ in x[1])):
    date, size, url = max(all_); looked += 1
    try:
        got = [t.decode("latin1") for b in names(url) for t in re.findall(rb"[\x20-\x7e]{4,}", b) if want.search(t.decode("latin1"))]
    except Exception as x:
        got = ["(its list can't be read: %s)" % type(x).__name__]
    if looked <= 25 or got: print("  %-46s %s %8.1f MB x%d %s" % (kind[:46], date, size / 1e6, len(all_), got[:6]))
