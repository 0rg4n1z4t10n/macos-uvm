#!/usr/bin/env python3
"""layout.py DISK.raw: partition map and, per HFS+ volume, what is blessed."""
import os, struct, sys, uuid

SEC = 512


def volumes(f, size):
    f.seek(0); head = f.read(SEC * 64)
    print("sector 0: %s  sector 1: %s" % (head[:16].hex(), head[512:528].hex()))
    if head[512:520] == b"EFI PART":
        tab, n, sz = struct.unpack("<QII", head[512 + 72:512 + 88])
        f.seek(tab * SEC); t = f.read(n * sz)
        for i in range(n):
            e = t[i * sz:(i + 1) * sz]
            if e[:16] != b"\0" * 16:
                a, b = struct.unpack("<QQ", e[32:48])
                yield "GPT %d %s %s" % (i + 1, uuid.UUID(bytes_le=e[:16]), e[56:128].decode("utf-16-le").rstrip("\0")), a, b - a + 1
        return
    for step in (1, 4, 8):
        if head[SEC * step:SEC * step + 2] == b"PM":
            for i in range(struct.unpack(">I", head[SEC * step + 4:SEC * step + 8])[0]):
                f.seek(SEC * step * (1 + i)); e = f.read(SEC)
                a, c = struct.unpack(">II", e[8:16])
                yield "APM %d (%d-byte blocks) %s" % (i + 1, step * SEC, e[48:80].rstrip(b"\0").decode()), a * step, c * step
            return
    yield "whole disk", 0, size // SEC


with open(sys.argv[1], "rb") as f:
    size = os.path.getsize(sys.argv[1])
    for name, start, count in volumes(f, size):
        f.seek(start * SEC + 1024); h = f.read(512)
        line = "%s: sector %d, %d sectors" % (name, start, count)
        if h[:2] in (b"H+", b"HX"):
            line += ", %s v%d, block size %d, attributes %#x, blessed folder %d, file %d, open folder %d, OS X folder %d" % (
                h[:2].decode(), *struct.unpack(">H", h[2:4]), *struct.unpack(">I", h[40:44]), *struct.unpack(">I", h[4:8]),
                *struct.unpack(">III", h[80:92]), *struct.unpack(">I", h[100:104]))
        print(line)
