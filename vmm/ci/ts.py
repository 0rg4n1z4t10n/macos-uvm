#!/usr/bin/env python3
"""Prefix each line from stdin with seconds since T0 (env UVM_T0, epoch float).

Usage: ... | ts.py OUT.log
Lines go to OUT.log as "  12.345 text". Carriage returns and NULs are dropped.
"""
import os, sys, time

t0 = float(os.environ.get("UVM_T0", time.time()))
out = open(sys.argv[1], "w", buffering=1)
buf = b""
while True:
    chunk = os.read(0, 4096)
    if not chunk:
        break
    buf += chunk
    while b"\n" in buf:
        line, buf = buf.split(b"\n", 1)
        text = line.replace(b"\r", b"").replace(b"\0", b"").decode("utf-8", "replace")
        out.write("%8.3f %s\n" % (time.time() - t0, text))
if buf:
    out.write("%8.3f %s\n" % (time.time() - t0, buf.decode("utf-8", "replace")))
