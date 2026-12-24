#!/usr/bin/env python3
"""Let programs with our entitlement name network interfaces: changes the one Apple asks for in a kernel
collection that is started directly (kcboot), so that nothing checks its signature.

netkey.py KERNEL_COLLECTION KEY
"""
import mmap, sys

APPLE = b"com.apple.networking.ionetworkstack.user-client"
path, key = sys.argv[1], sys.argv[2].encode()
if len(key) > len(APPLE):
    sys.exit("the key can have %d characters at most" % len(APPLE))
with open(path, "r+b") as f, mmap.mmap(f.fileno(), 0) as m:
    at, n = -1, 0
    while (at := m.find(APPLE + b"\0", at + 1)) >= 0:
        m[at:at + len(APPLE)] = key.ljust(len(APPLE), b"\0")
        n += 1
print("%s: %d changed" % (path, n))
sys.exit(n == 0)
