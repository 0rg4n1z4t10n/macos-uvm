#!/usr/bin/env python3
"""cacheable.py ROOT: which system libraries of an unpacked recovery Apple's cache tool takes, and what keeps the others out. Prints names only.
The tool leaves out a library if one that it names isn't there, also if the library can do without that one, as many in a recovery have to."""
import collections
import os
import struct
import sys

root = sys.argv[1]
LOADS = {0xC: False, 0x80000018: True, 0x8000001F: False, 0x80000023: False, 0x20: False}  # command: may be missing
libraries, why, installs = {}, {}, collections.defaultdict(list)


def slices(d):
    if d[:4] == b"\xca\xfe\xba\xbe" and struct.unpack(">I", d[4:8])[0] < 9:
        for k in range(struct.unpack(">I", d[4:8])[0]):
            cpu, sub, at, size, _ = struct.unpack(">5I", d[8 + 20 * k : 28 + 20 * k])
            if cpu == 0x1000007:
                yield sub & 0xFF, d[at : at + size]
    elif d[:8] == struct.pack("<2I", 0xFEEDFACF, 0x1000007):
        yield struct.unpack("<I", d[8:12])[0] & 0xFF, d


def text(d, at, end):
    start = at + struct.unpack("<I", d[at + 8 : at + 12])[0]
    return d[start:end].split(b"\0")[0].decode()


for top, _, names in os.walk(root):
    for name in names:
        path = os.path.join(top, name)
        at = path[len(root) :]
        if os.path.islink(path) or not at.startswith(("/usr/lib/", "/System/Library/", "/System/iOSSupport/")) or os.path.getsize(path) < 4096:
            continue
        with open(path, "rb") as f:
            found = sorted(slices(f.read()), key=lambda s: s[0] != 8)
        if not found:
            continue
        d = found[0][1]
        kind, commands, _, flags = struct.unpack("<4I", d[12:28])
        if kind != 6:
            continue
        needs, seen, install, o = [], set(), None, 32
        for _ in range(commands):
            c, n = struct.unpack("<2I", d[o : o + 8])
            seen.add(c)
            if c == 0xD:
                install = text(d, o, o + n)
            if c in LOADS:
                needs.append((text(d, o, o + n), LOADS[c]))
            o += n
        libraries[at] = needs
        installs[install].append(at)
        foreign = [need for need, _ in needs if not need.startswith(("/usr/lib/", "/System/Library/", "/System/iOSSupport/"))]
        reason = "names " + foreign[0] if foreign else "no split info" if 0x1E not in seen else "flat namespace" if not flags & 0x80 else "install name " + install if install != at else None
        if reason:
            why[at] = reason

alias = lambda n: os.path.realpath(root + n)[len(os.path.realpath(root)) :]
print(len(libraries), "libraries;", len(why), "can't be in a cache by themselves:")
for name, reason in sorted(why.items()):
    print("  ", name, "-", reason)
for install, files in sorted(installs.items(), key=str):
    if len(files) > 1:
        print("more than one say they are", install, "-", *sorted(files))
missing = collections.defaultdict(set)
while True:
    more = {}
    for name, needs in libraries.items():
        if name in why:
            continue
        for need, weak in needs:
            there = alias(need)
            if there not in libraries or there in why:
                more.setdefault(name, need)
                missing[need, weak].add(name)
    if not more:
        break
    why.update({n: "needs " + d for n, d in more.items()})
print(len(libraries) - len(why), "can; not there at all, and named by others:")
for (need, weak), by in sorted(missing.items(), key=lambda e: (-len(e[1]), e[0])):
    if alias(need) not in libraries:
        print("  ", need, "- may be missing" if weak else "- must be there", "-", len(by), "such as", sorted(by)[0])
