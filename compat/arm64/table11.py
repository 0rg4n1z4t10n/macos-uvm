#!/usr/bin/env python3
"""table11.py BUILD KEXT-EXECUTABLE:CLASS[<PARENT-EXECUTABLE:PARENT]...: the virtual functions of a driver's class, by slot: which it leaves pure, and which it makes itself where the parent is given. Names only."""
import sys
wanted, sys.argv = sys.argv[2:], sys.argv[:2]
from near11 import Driver
opened = {}


def table(path, cls):
    d = opened.get(path) or opened.setdefault(path, Driver(path))
    at = next((a for a, n in d.names.items() if n == "__ZTV%d%s" % (len(cls), cls)), None)
    out = []
    while at and len(out) < 1200:
        n = d.held(at + 16 + 8 * len(out))
        if not n and d.at(at + 16 + 8 * len(out)) and not any(d.b[d.at(at + 16 + 8 * len(out)):][:8]):
            break
        out.append(n or "?")
    return out


for one in wanted:
    child, _, parent = one.partition("<")
    t = table(*child.split(":"))
    p = table(*parent.split(":")) if parent else []
    own = [(i, n) for i, n in enumerate(t) if i >= len(p) or n != p[i]]
    print("##", sys.argv[1], one, len(t), "slots,", len(p), "in the parent")
    print("  pure", " ".join(str(i) for i, n in enumerate(t) if "pure_virtual" in n))
    if parent:
        print("  parent's pure", " ".join("%d" % i for i, n in enumerate(p) if "pure_virtual" in n))
        print("  own", " ".join("%d:%s" % x for x in own))
