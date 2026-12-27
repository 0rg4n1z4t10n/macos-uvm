#!/usr/bin/env python3
"""helper.py BUILD...: does the Intel half of Virtualization.framework's helper still have what a macOS guest needs?"""
import re, struct, sys
from look import MACHINES, volume

P = "/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine"
for build in sys.argv[1:]:
    e, im, v = volume(build)
    b = v.open(P)
    print("##", e["version"], build)
    for i in range(struct.unpack_from(">I", b, 4)[0]):
        c, _, o, s, _ = struct.unpack_from(">5I", b, 8 + 20 * i)
        t = {m.group().decode() for m in re.finditer(rb"com\.apple\.virtualization\.[a-z0-9.-]+", b[o:o + s])}
        print("  ", MACHINES.get(c), sorted(x[25:] for x in t if re.search(r"smc|boot-loader|avp|aes|ich9|graphics|secure|biom|key-store|sio|tpm|neural", x)))
