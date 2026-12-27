#!/usr/bin/env python3
"""added.py BUILD: what Apple adds to a driver's own description when it joins it with the kernel."""
import collections, plistlib, sys
from info import segment
from kexts import drivers, twice
from look import volume
from parts import im4p

e, im, v = volume(sys.argv[1])
a, _ = im4p(im.file(sorted(n for n in im.files if "kernelcache.release" in n)[0]))
info = plistlib.loads(segment(a, b"__PRELINK_INFO").rstrip(b"\0"))["_PrelinkInfoDictionary"]
have, c, bad = drivers(v), collections.Counter(), []
for x in info:
    d = have.get(x["CFBundleIdentifier"], {}).get("info", {})
    for k in set(x) | set(d):
        if k.startswith("IOKitPersonalities") and k in x and k in d:
            for n in set(x[k]) | set(d[k]):
                p, q = x[k].get(n), d[k].get(n)
                if p is None or q is None:
                    c["whole personality " + ("added" if q is None else "gone")] += 1
                    continue
                for y in set(p) | set(q):
                    if p.get(y) != q.get(y):
                        same = {q.get("CFBundleIdentifier"): "the personality's own identifier", x["CFBundleIdentifier"]: "the driver's identifier"}.get(p.get(y), str(p.get(y))[:60])
                        c[f"{k}: {y} {'added' if y not in q else 'gone' if y not in p else 'changed'}: {same}; own identifier {'there' if 'CFBundleIdentifier' in q else 'missing'}"] += 1
        elif x.get(k) != d.get(k):
            c[f"{k} {'added' if k not in d else 'gone' if k not in x else 'changed'}"] += 1
            if len(bad) < 3 and k == "CFBundleNumericVersion":
                bad.append((d.get("CFBundleVersion"), hex(x[k])))
for k, n in c.most_common():
    print(n, k)
for n, l in twice:
    print(n, "Apple took", [x["_PrelinkBundlePath"] for x in info if x["CFBundleIdentifier"] == n], *l, sep="\n   ")
