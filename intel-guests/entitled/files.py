#!/usr/bin/env python3
"""files.py BUILD PATTERN [TEXTS]: names and sizes of files whose path fits, on the system disk of a restore image and on its cryptex, and texts in Rosetta's own programs that fit."""
import re, sys
from look import cryptex, volume

e, im, v = volume(sys.argv[1])
want = re.compile(sys.argv[2])
texts = re.compile(sys.argv[3] if len(sys.argv) > 3 else r"runtime_|system_|_system|/usr/local|x86_64|[Vv]irtual|[Gg]uest|[Kk]ernel|hypervisor")
print("##", e["version"], e["build"], flush=True)
for name, disk in (("system", v), ("cryptex", cryptex(im))):
    seen = 0
    if not disk:
        continue
    for p, o, k in disk.walk("/"):
        seen += 1
        if want.search(p):
            print("FILE", name + ":" + p, disk.size(o) if k == 8 else k, flush=True)
            if k == 8 and re.search(r"rosetta|/oah|SecurityResearch/usr/bin", p) and disk.size(o) < 8 << 20:
                try:
                    b = disk.content(o)
                    t = {m.group().decode() for m in re.finditer(rb"[ -~]{6,200}", b)}
                    print("  TEXTS", sorted(x for x in t if texts.search(x))[:150])
                except ValueError as x:
                    print("  not read", x)
    print("looked at", seen, "names on", name, im.read >> 20, "MB", flush=True)
