#!/usr/bin/env python3
"""ridiff-probe.py VERSION: the first part of the "RIDIFF10" images in Apple's whole update, which says where the contents of the third go. Prints numbers only."""
import collections, lzma, os, re, struct, sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "ci"))
from wholeupdate import Stream, entry, opened

z = opened(entry(sys.argv[1])["update"])
for i in z.infolist():
    if not re.search(r"image_patches/cryptex-(app|system-x86_64)$", i.filename):
        continue
    with z.open(i) as f:
        head = f.read(62)
        s, b = Stream(f), b""
        places = struct.unpack_from("<4Q", head, 30)
        while len(b) < 1 << 24 and f.tell() < places[1] and s.more():
            b += s.b[s.at:]
            s.at = len(s.b)
        print("%s %s: %s, places %s, first part %d bytes" % (sys.argv[1], i.filename.rsplit("/", 1)[1], head[8:30].hex(" ", 2), places, len(b)))
        for at in range(0, 640, 32):
            print("%6d %s" % (at, b[at:at + 32].hex(" ", 4)))
        for at in range(len(b) - 160, len(b), 32):
            print("%6d %s" % (at, b[at:at + 32].hex(" ", 4)))
        print("bytes: " + " ".join("%02x:%d" % x for x in collections.Counter(b[40:]).most_common(24)), flush=True)
