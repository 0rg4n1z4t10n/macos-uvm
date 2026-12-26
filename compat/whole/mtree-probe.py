#!/usr/bin/env python3
"""mtree-probe.py VERSION: the form of the update's signed list of files: its fields, and a few entries."""
import collections, importlib.util, os, struct, sys, time, zipfile

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
spec = importlib.util.spec_from_file_location("whole", os.path.join(here, "whole-macos.py"))
whole = importlib.util.module_from_spec(spec); spec.loader.exec_module(whole)
from signed_list import signed_list

remote = whole.cache.Remote(whole.address(sys.argv[1]))
z = zipfile.ZipFile(remote)
start = time.time()
name, b = signed_list(whole.cache, z, remote)
print("%s: %s, signed by Apple, %d bytes unpacked, %.0f s; starts %r" % (sys.argv[1], name, len(b), time.time() - start, b[:300]))
if b[:4] in (b"YAA1", b"AA01"):
    at, keys, shown, n = 0, collections.Counter(), 0, 0
    while at < len(b):
        size = struct.unpack_from("<H", b, at + 4)[0]
        h, blobs = whole.header(b[at + 6:at + size])
        at += size + sum(s for _, s in blobs)
        n += 1
        keys["%s %s" % (chr(h.get("TYP", 63)), " ".join(list(h) + [k for k, _ in blobs]))] += 1
        if n in (1, 2, 3) or h.get("PAT") in ("usr/bin/zsh", "System/Library/dyld", "System/Library/KernelCollections/BootKernelExtensions.kc", "bin", "etc", "usr/bin/vi"):
            print({k: v.hex() if isinstance(v, bytes) else v for k, v in h.items()}, blobs)
    print("%d entries" % n)
    for k, c in keys.most_common(12):
        print("%8d %s" % (c, k))
