#!/usr/bin/env python3
"""get_kernel.py URL OUT [TREE]: the kernel of a Mac in a VM out of a restore image on Apple's server, unpacked, and its device tree. Reads only the parts it needs."""
import struct
import sys
import urllib.request
import zlib

import liblzfse


def get(url, start, length):
    with urllib.request.urlopen(urllib.request.Request(url, headers={"Range": "bytes=%d-%d" % (start, start + length - 1)}), timeout=120) as r:
        return r.read()


def members(url):
    with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as r:
        total = int(r.headers["Content-Length"])
    tail = get(url, total - 70000, 70000)
    size, at = struct.unpack_from("<2I", tail, tail.rfind(b"PK\x05\x06") + 12)
    big = tail.rfind(b"PK\x06\x06")
    if big >= 0:
        size, at = struct.unpack_from("<2Q", tail, big + 40)
    d, p = get(url, at, size), 0
    while d[p:p + 4] == b"PK\x01\x02":
        way, = struct.unpack_from("<H", d, p + 10)
        packed, full, n, x, c = struct.unpack_from("<2I3H", d, p + 20)
        off, = struct.unpack_from("<I", d, p + 42)
        extra, q = d[p + 46 + n:p + 46 + n + x], 0
        while q + 4 <= len(extra):
            kind, length = struct.unpack_from("<2H", extra, q)
            if kind == 1:
                wide = list(struct.unpack_from("<%dQ" % (length // 8), extra, q + 4))
                full = wide.pop(0) if full == 0xFFFFFFFF else full
                packed = wide.pop(0) if packed == 0xFFFFFFFF else packed
                off = wide.pop(0) if off == 0xFFFFFFFF else off
            q += 4 + length
        yield d[p + 46:p + 46 + n].decode(), way, packed, off
        p += 46 + n + x + c


def fetch(url, m):
    name, way, packed, off = m
    head = get(url, off, 30)
    data = get(url, off + 30 + sum(struct.unpack_from("<2H", head, 26)), packed)
    return zlib.decompress(data, -15) if way == 8 else data


def der(b, p):
    n, p = b[p + 1], p + 2
    if n & 0x80:
        n, p = int.from_bytes(b[p:p + (n & 0x7F)], "big"), p + (n & 0x7F)
    return b[p:p + n], p + n


def unpack(b):
    b, p = der(b, 0)[0], 0
    for _ in range(4):
        v, p = der(b, p)
    return liblzfse.decompress(v) if v[:3] == b"bvx" else v


def parts(url):
    """The kernel, the device tree and how many kernels the image has; None if it has none for a VM."""
    every = list(members(url))
    kernels = [m for m in every if "kernelcache" in m[0]]
    ours = [m for m in kernels if "vma2" in m[0] and "release" in m[0]]
    tree = [m for m in every if "DeviceTree.vma2" in m[0]]
    return (unpack(fetch(url, ours[0])), unpack(fetch(url, tree[0])), len(kernels)) if ours and tree else None


def main():
    kernel, tree, count = parts(sys.argv[1])
    for path, data in zip(sys.argv[2:], (kernel, tree)):
        open(path, "wb").write(data)
    print(count, "kernels in the image; took the one for a VM, unpacked", len(kernel), "bytes")


if __name__ == "__main__":
    main()
