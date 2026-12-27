#!/usr/bin/env python3
"""trees.py LIST BUILD: each value of the device tree of a virtual Mac, as far as it's short."""
import json, sys
from image import Image
from parts import im4p, tree

e = next(e for e in json.load(open(sys.argv[1])) if e["build"] == sys.argv[2])
im = Image(e["url"])
for f in im.files:
    if "DeviceTree.vma" in f and f.endswith("im4p"):
        print("##", e["version"], f)
        last = None
        for k, v in tree(im4p(im.file(f[len(im.under):]))[0]).items():
            at, name = k.rsplit(":", 1)
            if at != last:
                print(at)
            last = at
            print("   ", name, "=", v)
