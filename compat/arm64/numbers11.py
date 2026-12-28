#!/usr/bin/env python3
"""numbers11.py LIST...: which number each function of a library passes to IOConnectCall..., in lists of diff11.py, side by side. Names and numbers only."""
import json, re, sys
out = []
for p in sys.argv[1:]:
    f, got = json.load(open(p)), {}
    for n, lines in f.items():
        w = None
        for l in lines:
            m = re.match(r"(?:mov|movz|orr) w1, (?:wzr, )?#(\w+)", l)
            if m:
                w = int(m[1], 0)
            elif re.match(r"\S+ [wx]1,", l):
                w = None
            if l.startswith(("bl ", "b ")) and l.split()[1] not in ("+",) and w is not None and (l.split()[1] == "outside" or "IOConnect" in l):
                got.setdefault(n, []).append(w)
                w = None
    out.append(got)
for n in sorted(set().union(*out), key=lambda n: (next((g[n] for g in out if n in g)), n)):
    if len({tuple(g.get(n, ())) for g in out}) > 1:
        print("  ", n, *(g.get(n) for g in out))
print("the same:", len([n for n in out[0] if all(g.get(n) == out[0][n] for g in out)]))
