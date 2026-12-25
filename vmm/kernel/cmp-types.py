#!/usr/bin/env python3
"""Compare C++ classes and exported structs between two kernels by their debug info.

Usage: PYTHONPATH=$(xcrun lldb -P) xcrun python3 cmp-types.py OURS APPLES [NAME ...]
OURS and APPLES are kernel binaries with a .dSYM next to them. Without names it compares every
class that has a vtable in both. Prints sizes and the first member that differs.
"""
import subprocess
import sys

import lldb


def classes(path):
    out = subprocess.run(["xcrun", "nm", "-j", path], capture_output=True, text=True).stdout.split()
    names = subprocess.run(["xcrun", "c++filt"], input="\n".join(n for n in out if n.startswith("__ZTV")),
                           capture_output=True, text=True).stdout.splitlines()
    return {n[len("vtable for "):] for n in names if n.startswith("vtable for ")}


def members(t):
    r = []
    for i in range(t.GetNumberOfDirectBaseClasses()):
        b = t.GetDirectBaseClassAtIndex(i)
        r.append((b.GetOffsetInBytes(), "base " + b.GetName(), b.GetType().GetByteSize()))
    for i in range(t.GetNumberOfFields()):
        f = t.GetFieldAtIndex(i)
        r.append((f.GetOffsetInBits() / 8, f.GetName() or "?", f.GetType().GetByteSize()))
    return r


def find(target, name):
    best = None
    for t in target.FindTypes(name):
        if t.GetByteSize() and (best is None or t.GetByteSize() > best.GetByteSize()):
            best = t
    return best


def main():
    ours, apples = sys.argv[1:3]
    names = sys.argv[3:] or sorted(classes(ours) & classes(apples))
    dbg = lldb.SBDebugger.Create()
    a, b = (dbg.CreateTargetWithFileAndArch(p, "x86_64") for p in (ours, apples))
    same = missing = 0
    for n in names:
        x, y = find(a, n), find(b, n)
        if not x or not y:
            missing += 1
            continue
        mx, my = members(x), members(y)
        if x.GetByteSize() == y.GetByteSize() and [m[::2] for m in mx] == [m[::2] for m in my]:
            same += 1
            continue
        diff = next(((p, q) for p, q in zip(mx + [None], my + [None]) if p != q), None)
        print("%-34s %5d here, %5d Apple's; first difference: %s" % (n, x.GetByteSize(), y.GetByteSize(), diff))
    print("%d compared the same, %d without debug info in one of them" % (same, missing))


main()
