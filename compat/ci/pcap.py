#!/usr/bin/env python3
"""pcap.py FILE: print what the guest sent: DHCP requests, then other frames."""
import os, struct, sys

d = open(sys.argv[1], "rb").read() if os.path.exists(sys.argv[1]) else b""
off, dhcp, other, addr = 24, 0, 0, ""
while off + 16 <= len(d):
    n = struct.unpack_from("<I", d, off + 8)[0]
    f = d[off + 16:off + 16 + n]
    off += 16 + n
    if f[6:12] == bytes.fromhex("52540075766d"):
        if f[12:14] == b"\x08\0" and f[23:24] == b"\x11" and f[36:38] == b"\0C":
            dhcp += 1
        else:
            other += 1
            if f[12:14] == b"\x08\0" and f[26:27] == b"\x0a":
                addr = ".".join(str(b) for b in f[26:30])
if dhcp or other:
    print("DHCP requests %d, other frames %d, address %s" % (dhcp, other, addr or "none yet"))
