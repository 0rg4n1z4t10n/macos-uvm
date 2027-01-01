#!/usr/bin/env python3
"""needs.py ROOT NAMES PROGRAM...: the libraries that each PROGRAM under ROOT, and those that come with it, load, and which of them are neither under ROOT
nor in NAMES, a list of the system's files."""
import os, struct, sys

root, names = sys.argv[1], {line.strip().lstrip("/") for line in open(sys.argv[2], encoding="utf-8", errors="replace")}

def commands(path):
    data = open(path, "rb").read(1 << 20)
    if data[:4] == b"\xca\xfe\xba\xbe":
        for i in range(struct.unpack(">I", data[4:8])[0]):
            kind, _, at, size, _ = struct.unpack(">5I", data[8 + 20 * i:28 + 20 * i])
            if kind == 0x1000007:
                with open(path, "rb") as f:
                    f.seek(at)
                    data = f.read(1 << 20)
    if data[:4] != b"\xcf\xfa\xed\xfe":
        return
    at = 32
    for _ in range(struct.unpack("<I", data[16:20])[0]):
        kind, size = struct.unpack("<2I", data[at:at + 8])
        yield kind & 0xffffff, data[at:at + size], bool(kind & 0x80000000)
        at += size

def text(c):
    return c[struct.unpack("<I", c[8:12])[0]:].split(b"\0")[0].decode()

seen, ask = set(), [p.lstrip("/") for p in sys.argv[3:]]
while ask:
    path = ask.pop()
    if path in seen:
        continue
    seen.add(path)
    loads, places, oldest = [], [], None
    for kind, c, must in commands(os.path.join(root, path)):
        if kind in (0xc, 0x18, 0x1f, 0x23):
            loads.append((text(c), kind == 0x18))
        elif kind == 0x1c:
            places.append(text(c))
        elif kind == 0x24:
            oldest = c[8:12]
        elif kind == 0x32:
            oldest = c[12:16]
    print(path, "needs macOS", "%d.%d" % (oldest[2], oldest[1]) if oldest else "?")
    for name, weak in loads:
        tries = [p + name[6:] for p in places] if name.startswith("@rpath") else [name]
        tries = [os.path.normpath(t.replace("@executable_path", os.path.dirname("/" + path)).replace("@loader_path", os.path.dirname("/" + path))).lstrip("/") for t in tries]
        here = next((t for t in tries if os.path.exists(os.path.join(root, t))), None)
        if here:
            ask.append(here)
        else:
            print("   ", "there  " if any(t in names for t in tries) else "weak, missing" if weak else "MISSING", name)
