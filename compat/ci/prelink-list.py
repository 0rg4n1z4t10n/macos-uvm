#!/usr/bin/env python3
"""prelink-list.py KERNEL MEMORY: is the driver list that the loader shortened still whole?"""
import re, struct, sys
import xml.etree.ElementTree as ET

BASE = 0xFFFFFF8000000000
with open(sys.argv[1], "rb") as f:
    k = f.read()
at, place = 32, None
for _ in range(struct.unpack_from("<I", k, 16)[0]):
    cmd, size = struct.unpack_from("<2I", k, at)
    if cmd == 0x19 and k[at + 8:at + 24].rstrip(b"\0") == b"__PRELINK_INFO":
        for s in range(struct.unpack_from("<I", k, at + 64)[0]):
            sect = at + 72 + 80 * s
            if k[sect:sect + 16].rstrip(b"\0") == b"__info":
                place = struct.unpack_from("<2QI", k, sect + 32)
    at += size
if place is None:
    sys.exit("LIST no __info section")
with open(sys.argv[2], "rb") as f:
    f.seek(place[0] - BASE)
    now = f.read(place[1]).split(b"\0")[0]
was = k[place[2]:place[2] + place[1]].split(b"\0")[0]


def read(text):
    root = ET.fromstring(re.sub(rb"<!DOCTYPE[^>]*>", b"", text))
    ids, missing = set(), 0
    for e in root.iter():
        if "ID" in e.attrib:
            ids.add(e.attrib["ID"])
        if "IDREF" in e.attrib and e.attrib["IDREF"] not in ids:
            missing += 1
    return text.count(b"<key>_PrelinkBundlePath</key>") or text.count(b"<key>CFBundleIdentifier</key>"), missing


(a, x), (b, y) = read(was), read(now)
good = a == b and x == y == 0
print("LIST %s: %d drivers before, %d after, %d references to nothing, %d bytes before, %d after" % ("whole" if good else "WRONG", a, b, y, len(was), len(now)))
sys.exit(not good)
