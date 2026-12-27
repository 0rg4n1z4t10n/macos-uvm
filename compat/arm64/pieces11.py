#!/usr/bin/env python3
"""pieces11.py VERSION LIST PARTS: how little of a whole update has to be read for the A12Z's kernel and the drivers of LIST. Each archive is packed in pieces that can be read alone. PARTS is update11.py's list."""
import concurrent.futures, json, lzma, os, struct, sys
from update11 import whole, zipfile

KERNEL = "System/Library/Kernels/kernel.release.t8020"


def look(job):
    url, name, tops = job
    remote = whole.cache.Remote(url)
    z = zipfile.ZipFile(remote)
    info = z.getinfo(name)
    b = z.read(name)
    each, p, start, packed, raw = struct.unpack_from(">Q", b, 4)[0], 12, [0], [], bytearray()
    while p < len(b):
        size, n = struct.unpack_from(">2Q", b, p)
        d = b[p + 16:p + 16 + n]
        raw += lzma.decompress(d) if d[:6] == b"\xfd7zXZ\0" else d
        start.append(len(raw)), packed.append(n + 16)
        p += 16 + n
    at, want = 0, set()
    while at < len(raw):
        n, = struct.unpack_from("<H", raw, at + 4)
        h, blobs = whole.header(bytes(raw[at + 6:at + n]))
        end, path = at + n + sum(s for _, s in blobs), h.get("PAT", "")
        if path == KERNEL or path.startswith("System/Library/Extensions/") and path.split("/")[3] in tops:
            want.update(range(at // each, (end - 1) // each + 1))
        at = end
    return name.rsplit("/", 1)[-1], info.compress_type, each, len(packed), len(want), sum(packed[i] for i in want), len(b)


if __name__ == "__main__":
    url, tops = whole.address(sys.argv[1]), {l.split()[1].split("/")[0] for l in open(sys.argv[2])}
    names = sorted({n for path, (n, _) in json.load(open(sys.argv[3])).items() if path == KERNEL or path.startswith("System/Library/Extensions/") and path.split("/")[3] in tops})
    total = 0
    with concurrent.futures.ProcessPoolExecutor(2) as pool:
        for name, method, each, n, want, size, all_ in pool.map(look, [(url, n, tops) for n in names]):
            total += size
            print(f"{name}: {'plain' if not method else 'packed again'} in the zip, pieces of {each >> 20} MB, {want} of {n} needed, {size / 1e6:.0f} of {all_ / 1e6:.0f} MB")
    print(f"together {total / 1e6:.0f} MB")
