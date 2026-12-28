#!/usr/bin/env python3
"""Grab one frame from an unauthenticated VNC server and save it as PPM.

Usage: vncshot.py PORT OUT.ppm [HOST]
Speaks just enough RFB 3.8: security None, raw encoding, 32-bit pixels.
"""
import socket, struct, sys

port, out = int(sys.argv[1]), sys.argv[2]
host = sys.argv[3] if len(sys.argv) > 3 else "127.0.0.1"
s = socket.create_connection((host, port), timeout=10)

def recv(n):
    b = b""
    while len(b) < n:
        c = s.recv(n - len(b))
        if not c:
            raise EOFError("server closed")
        b += c
    return b

ver = recv(12)
s.sendall(b"RFB 003.008\n" if ver >= b"RFB 003.008" else ver)
n = recv(1)[0]
if n == 0:
    raise SystemExit("refused: " + recv(struct.unpack(">I", recv(4))[0]).decode(errors="replace"))
types = recv(n)
if 1 not in types:
    raise SystemExit("server wants authentication: %r" % list(types))
s.sendall(b"\x01")
if struct.unpack(">I", recv(4))[0] != 0:
    raise SystemExit("security handshake failed")
s.sendall(b"\x01")  # shared
w, h = struct.unpack(">HH", recv(4))
recv(16)
recv(struct.unpack(">I", recv(4))[0])
# 32 bpp, depth 24, little endian, true colour, R<<16 G<<8 B
s.sendall(struct.pack(">B3xBBBBHHHBBB3x", 0, 32, 24, 0, 1, 255, 255, 255, 16, 8, 0))
# Raw plus the pseudo-encodings Virtualization.framework's server insists on
# (it aborts the VM without them): DesktopSize, ExtendedDesktopSize, LastRect.
encs = [0, -223, -308, -224]
s.sendall(struct.pack(">BxH", 2, len(encs)) + b"".join(struct.pack(">i", e) for e in encs))
s.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, w, h))
fb = bytearray(w * h * 4)
got = False
while not got:
    t = recv(1)[0]
    if t == 0:
        _, nrect = struct.unpack(">BH", recv(3))
        for _ in range(nrect):
            x, y, rw, rh, enc = struct.unpack(">HHHHi", recv(12))
            if enc == -224:  # LastRect
                break
            if enc == -223:  # DesktopSize: new size, no data
                w, h = rw, rh
                fb = bytearray(w * h * 4)
                continue
            if enc == -308:  # ExtendedDesktopSize: screen list
                nscreens = recv(4)[0]
                recv(16 * nscreens)
                w, h = rw, rh
                fb = bytearray(w * h * 4)
                continue
            if enc != 0:
                raise SystemExit("unexpected encoding %d" % enc)
            data = recv(rw * rh * 4)
            for row in range(rh):
                o = ((y + row) * w + x) * 4
                fb[o:o + rw * 4] = data[row * rw * 4:(row + 1) * rw * 4]
            got = True
        if not got:  # only a resize so far: ask for the whole screen again
            s.sendall(struct.pack(">BBHHHH", 3, 0, 0, 0, w, h))
    elif t == 2:
        continue
    elif t == 3:
        recv(3)
        recv(struct.unpack(">I", recv(4))[0])
    elif t == 1:
        _, _, nc = struct.unpack(">BHH", recv(5))
        recv(nc * 6)
    else:
        raise SystemExit("unexpected message %d" % t)
with open(out, "wb") as f:
    f.write(b"P6\n%d %d\n255\n" % (w, h))
    px = bytearray(w * h * 3)
    px[0::3] = fb[2::4]
    px[1::3] = fb[1::4]
    px[2::3] = fb[0::4]
    f.write(px)
print("%s: %dx%d" % (out, w, h))
