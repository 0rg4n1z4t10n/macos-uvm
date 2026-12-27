#!/usr/bin/env python3
"""waits11.py BUILD REGEX [ID]: drivers for Apple silicon on a build's system disk whose devices, libraries or name match REGEX; with every description of the driver ID. Runs like disk11.py."""
import re, sys
from apfs import File
from kexts import drivers
from look import volume, slices

e, im, v = volume(sys.argv[1])
want = re.compile(sys.argv[2], re.I)
print("##", e["version"], e["build"])
for name, x in sorted(drivers(v).items()):
    i = x["info"]
    ps = {k: q for n in i if n.startswith("IOKitPersonalities") for k, q in i[n].items()}
    if len(sys.argv) > 3 and name == sys.argv[3]:
        for k, q in ps.items():
            print(" *", k, {a: b for a, b in q.items() if a not in ("CFBundleIdentifier", "IOPersonalityPublisher")})
    hit = [(k, q.get("IONameMatch"), q.get("IOProviderClass"), q.get("IOClass")) for k, q in ps.items() if want.search(str(q.get("IONameMatch", ""))) or want.search(str(q.get("IOClass", "")))]
    if hit or want.search(name):
        print(name, slices(File(v, v.find(x["exe"])[0]).read(0, 4096)) if x["exe"] else "no program", str(hit)[:500], sorted(i.get("OSBundleLibraries", {})))
