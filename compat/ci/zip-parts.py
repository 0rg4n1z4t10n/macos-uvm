#!/usr/bin/env python3
"""zip-parts.py ADDRESS: the parts of a whole update that hold images, and how each begins: names, sizes and the first bytes of Apple's patch headers."""
import re, sys

from wholeupdate import opened

z = opened(sys.argv[1])
for i in z.infolist():
    if re.search(r"image_patches/|trustcache$|payload\.00[0-3]$", i.filename) and i.file_size:
        print("%12d %s %s" % (i.file_size, i.filename.split("AssetData/")[-1], z.open(i).read(96).hex(" ", 4) if "/image_patches/" in i.filename or "payload." in i.filename else ""))
