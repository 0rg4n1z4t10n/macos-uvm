#!/usr/bin/env python3
"""cryptex-facts.py VERSION: how the image with the library cache for Intel lies in Apple's whole update of 13 or later, and how large it is when unpacked.
A "RIDIFF10" patch to nothing: a header whose three last numbers are the places and sizes of its pbzx parts, the last of them the contents. Prints numbers and the
kind of image only. `cryptex-facts.py 10`: sizes of Apple's last full installers of 10.x."""
import collections, io, json, lzma, os, re, struct, sys, time, urllib.request, zipfile

here = os.path.dirname(os.path.abspath(__file__))
text = open(os.path.join(here, "base-from-zip.py")).read()
exec(compile(text[:text.index("\nz = zipfile")], "base-from-zip.py", "exec"))
if sys.argv[1] == "10":
    for a in json.load(open(os.path.join(here, "..", "releases.json")))["addresses"]:
        if a["major"].startswith("10.") and a["kind"] == "installer" and re.search("InstallESDDmg.pkg|InstallMacOSX.dmg|InstallOS.dmg", a["url"]) and "http:" not in a["url"][:5] or a["url"].endswith("RecoveryImage/../InstallESD.dmg"):
            try:
                with urllib.request.urlopen(urllib.request.Request(a["url"], method="HEAD"), timeout=60) as r:
                    print("%s %s: %.2f GB %s" % (a["version"], a["build"], int(r.headers["Content-Length"]) / 1e9, a["url"].rsplit("/", 1)[1]))
            except OSError as e:
                print("%s %s: %s" % (a["version"], a["build"], e))
    sys.exit()
entry = next(e for e in json.load(open(os.path.join(here, "..", "recoveries.json")))["recoveries"] if sys.argv[1] == e["version"] and e.get("update"))
z = zipfile.ZipFile(io.BufferedReader(Remote(entry["update"]), 1 << 20))
for i in z.infolist():
    if re.search(r"mtree|root_hash|canonical|SystemVolume|x86legacy|digest\.db|\.bom$", i.filename) and not re.search(r"arm64|\bj\d+", i.filename):
        head = z.open(i).read(24) if i.file_size else b""
        print("  signed? %10d %s %r" % (i.file_size, i.filename, head))
for i in z.infolist():
    if not re.search(r"image_patches/cryptex-(app|system-x86_64)$", i.filename):
        continue
    with z.open(i) as f:
        head = f.read(62)
        print("%s %s: %d bytes, header %s" % (entry["version"], i.filename.rsplit("/", 1)[1], i.file_size, head.hex(" ", 2)))
        at, part, total, pieces, start, zeros = 62, 0, 0, 0, None, 0
        while True:
            b = f.read(4)
            if b == b"pbzx":
                if part:
                    print("  part %d: %d pieces, %d bytes unpacked, first %r" % (part, pieces, total, start))
                part, total, pieces, start, at = part + 1, 0, 0, None, at + 12
                f.read(8)
                continue
            b += f.read(12)
            if len(b) < 16:
                break
            n, packed = struct.unpack(">2Q", b)
            if n > 1 << 27 or packed > n:
                print("  at %d: no piece: %s" % (at, b.hex(" ", 4)))
                break
            data = f.read(packed)
            if pieces == 0:
                whole = lzma.decompress(data) if data[:4] == b"\xfd7zX" else data
                start = (len(whole), whole[32:36], whole[:16].hex(" ", 4))
            at, total, pieces = at + 16 + packed, total + n, pieces + 1
        print("  part %d: %d pieces, %d bytes unpacked, first %r; ended at %d" % (part, pieces, total, start, at), flush=True)
