#!/usr/bin/env python3
"""diskid.py SPEC OUT: an id for the disk that hostfs makes from SPEC: its lines, the size and time of the Mac's files
and folders they name, and the contents of the files that the build made in OUT."""
import hashlib, os, sys

spec, out = sys.argv[1:]
h = hashlib.sha256()
for text in open(spec):
    h.update(text.replace(out, "@").encode())
    f = text.rstrip("\n").split("\t")
    if f[0] not in ("file", "tree", "cache"):
        continue
    if not f[1].startswith(out + "/"):
        s = os.stat(f[1])
        h.update(b"%d %d" % (s.st_size, s.st_mtime_ns))
        continue
    files = [f[1]] if f[0] == "file" else sorted(os.path.join(d, n) for d, _, names in os.walk(f[1]) for n in names)
    for path in files:
        h.update(path.replace(out, "@").encode())
        if os.path.islink(path):
            h.update(os.readlink(path).encode())
        else:
            with open(path, "rb") as file:
                h.update(file.read())
print(h.hexdigest()[:12])
