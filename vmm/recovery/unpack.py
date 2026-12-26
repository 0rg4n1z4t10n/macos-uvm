#!/usr/bin/env python3
"""Store files that macOS keeps compressed (decmpfs) as plain ones: unpack.py PATH... Needs root."""
import os, shutil, stat, sys

UF_COMPRESSED = 0x20
files = size = 0


def unpack(path):
    global files, size
    st = os.lstat(path)
    if not stat.S_ISREG(st.st_mode) or not st.st_flags & UF_COMPRESSED:
        return
    new = path + ".uvm"
    with open(path, "rb") as a, open(new, "wb") as b:
        shutil.copyfileobj(a, b, 1 << 20)
    os.chown(new, st.st_uid, st.st_gid)
    os.chmod(new, stat.S_IMODE(st.st_mode))
    os.utime(new, ns=(st.st_atime_ns, st.st_mtime_ns))
    os.rename(new, path)
    files += 1
    size += st.st_size


for top in sys.argv[1:]:
    if not os.path.isdir(top) or os.path.islink(top):
        unpack(top)
        continue
    for d, _, names in os.walk(top):
        for n in names:
            unpack(os.path.join(d, n))
print("unpacked %d files, %.0f MB" % (files, size / 1e6))
