#!/usr/bin/env python3
"""recovery.py IMAGES VERSION OUT: a version's recovery disk for a virtual Mac, from Apple's restore image or whole update."""
import json, plistlib, sys
from image import Image

e = next(e for e in json.load(open(sys.argv[1])) if e["version"] == sys.argv[2])
im = Image(e["url"])
bm = plistlib.loads(im.file("BuildManifest.plist"))
name = next(i["Manifest"]["BaseSystem"]["Info"]["Path"] for i in bm["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap" and i["Info"].get("RestoreBehavior", "Erase") == "Erase" and "BaseSystem" in i["Manifest"])
if im.under + name not in im.files:
    name = next(n for n in im.files if n.endswith("arm64eBaseSystem.dmg"))[len(im.under):]
b = im.file(name)
open(sys.argv[3], "wb").write(b)
print(e["version"], e["build"], name.rsplit("/", 1)[1], len(b), "bytes, starts with", b[:4], "ends in", b[-512:-508])
