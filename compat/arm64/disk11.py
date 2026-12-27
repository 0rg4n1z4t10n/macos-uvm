#!/usr/bin/env python3
"""disk11.py BUILD REGEX: the kernels on a build's system disk, and its drivers whose name or devices match: for which processors, and what they wait for. Runs in the folder compat/virtualmac1 of the
branch that has the disk reader. Names only."""
import re, sys
from apfs import File
from kexts import drivers
from look import slices, volume

e, im, v = volume(sys.argv[1])
want = re.compile(sys.argv[2], re.I)
d = v.dir(v.find("/System/Library/Kernels")[0])
print("##", e["version"], e["build"], {n: v.size(i) for n, (i, k) in sorted(d.items()) if k == 8})
found = drivers(v)
print(len(found), "drivers")
for name, x in sorted(found.items()):
    if want.search(name) or want.search(x["path"]):
        i = x["info"]
        waits = [(q.get("IONameMatch") or q.get("IOPCIPrimaryMatch") or q.get("IOPCIMatch") or q.get("IOVirtIOPrimaryMatch") or q.get("IOPropertyMatch") or "", q.get("IOProviderClass"), q.get("IOClass"))
                 for k in i if k.startswith("IOKitPersonalities") for q in i[k].values()]
        print(name, i.get("CFBundleVersion"), slices(File(v, v.find(x["exe"])[0]).read(0, 4096)) if x["exe"] else "no program", str(waits)[:330], sorted(i.get("OSBundleLibraries", {}))[:12] if len(sys.argv) > 3 else "")
print("read", im.read >> 20, "MB")
