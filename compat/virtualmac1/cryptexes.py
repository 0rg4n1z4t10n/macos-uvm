#!/usr/bin/env python3
"""cryptexes.py BUILD: the disks beside the system disk in an image, and where the shared cache lies."""
import plistlib, sys
from look import open_disk, volume

e, im, v = volume(sys.argv[1])
seen = {}
for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]:
    for k, m in i["Manifest"].items():
        p = m.get("Info", {}).get("Path", "")
        if "ryptex" in k or p.endswith((".dmg", ".aea")):
            seen.setdefault((k, p), set()).add(i["Info"].get("DeviceClass"))
for (k, p), d in sorted(seen.items()):
    print(k, p, im.files.get(im.under + p, (None,))[0:3], len(d), sorted(map(str, d))[:4])
for p in sorted({p for k, p in seen if k == "Cryptex1,SystemOS"}):
    try:
        w = open_disk(im, im.under + p)
        print(p, w.name, [n for n, _ in w.vols], sorted(w.dir(2)))
        for f in ("/System/Library", "/System/Library/dyld", "/System/Library/Caches/com.apple.dyld"):
            try:
                print(f, sorted(w.dir(w.find(f)[0]))[:40])
            except FileNotFoundError:
                print("none", f)
    except Exception as x:
        print(p, repr(x)[:200])
