#!/usr/bin/env python3
"""Name the addresses of a panic's backtrace: panicsym.py SERIAL_LOG KERNEL [KEXT_BINARY ...]"""
import bisect
import os
import re
import subprocess
import sys


def run(*a):
    return subprocess.run(a, capture_output=True, text=True).stdout


def symbols(path):
    t = []
    for line in run("xcrun", "nm", "-n", "-arch", "x86_64", path).splitlines():
        p = line.split()
        if len(p) == 3 and p[1] in "tT":
            t.append((int(p[0], 16), p[2]))
    return t


def name(table, addr):
    i = bisect.bisect_right(table, (addr, "~")) - 1
    if i < 0:
        return hex(addr)
    return "%s + %#x" % (run("xcrun", "c++filt", table[i][1]).strip() or table[i][1], addr - table[i][0])


def text_start(path):
    segs = re.findall(r"segname (\S+)\s+vmaddr (0x\w+)", run("xcrun", "otool", "-l", "-arch", "x86_64", path))
    d = {n: int(v, 16) for n, v in reversed(segs)}
    return d.get("__TEXT_EXEC", d.get("__TEXT", 0))


def main():
    log = open(sys.argv[1], errors="replace").read()
    kernel = symbols(sys.argv[2])
    slide = int(re.search(r"Kernel slide:\s+(0x\w+)", log).group(1), 16)
    kexts = {os.path.basename(p): (symbols(p), text_start(p)) for p in sys.argv[3:]}
    ranges = [(int(a, 16), int(b, 16), n.split(".")[-1]) for n, a, b in
              re.findall(r"(com\.\S+?)\([\d.a-z]+\)\[\S+?\]@(0x\w+)->(0x\w+)", log)]
    rip = re.search(r"RIP: (0x\w+)", log).group(1)
    for a in [rip] + re.findall(r"0x\w+ : (0x\w+)", log):
        v = int(a, 16)
        where = next((r for r in ranges if r[0] <= v <= r[1]), None)
        if where:
            t = kexts.get(where[2])
            print(a, where[2], name(t[0], v - where[0] + t[1]) if t else "+%#x" % (v - where[0]))
        else:
            print(a, "kernel", name(kernel, v - slide))


main()
