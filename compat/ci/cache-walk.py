#!/usr/bin/env python3
"""cache-walk.py VERSION: are the files of the library cache for Intel whole and one after another in the contents of cryptex-system-x86_64, so that they can be
taken out without Apple's private function? Follows them by the sizes in their own headers. Prints sizes and places only."""
import collections, concurrent.futures, io, json, lzma, os, re, struct, sys, time, urllib.request, zipfile

here = os.path.dirname(os.path.abspath(__file__))
text = open(os.path.join(here, "base-from-zip.py")).read()
exec(compile(text[:text.index("\nz = zipfile")], "base-from-zip.py", "exec"))
entry = next(e for e in json.load(open(os.path.join(here, "..", "recoveries.json")))["recoveries"] if sys.argv[1] == e["version"] and e.get("update"))
z = zipfile.ZipFile(io.BufferedReader(Remote(entry["update"]), 1 << 20))
name = next(n for n in z.namelist() if n.endswith("image_patches/cryptex-system-x86_64"))


def pieces(f):
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        waiting, more = collections.deque(), True
        while more or waiting:
            while more and len(waiting) < 32:
                b = f.read(16)
                if len(b) < 16:
                    more = False
                    break
                n, packed = struct.unpack(">2Q", b)
                data = f.read(packed)
                waiting.append(pool.submit(lzma.decompress, data) if data[:6] == b"\xfd7zXZ\0" else pool.submit(bytes, data))
            if waiting:
                yield waiting.popleft().result()


with z.open(name) as f:
    head = f.read(62)
    last = struct.unpack_from("<Q", head, 46)[0]
    f.read(last - 62)
    if f.read(12)[:4] != b"pbzx":
        sys.exit("the last part isn't at %d: %s" % (last, head.hex(" ", 2)))
    b, base, at, found, total = b"", 0, 0, [], 0
    for piece in pieces(f):
        total += len(piece)
        b, base = b[max(0, at - base):] if at - base < len(b) else b"", max(base, min(at, base + len(b)))
        b += piece
        while at >= base and at - base + 0x200 <= len(b):
            h = b[at - base:at - base + 0x200]
            if h[:7] != b"dyld_v1":
                if not found or found[-1][0]:
                    found.append((0, at, h[:8]))
                    print("  no cache file at %d (0x%x): %r" % (at, at, h[:16]))
                at += 4096
                continue
            offset, size = struct.unpack_from("<2Q", h, 0x28)
            found.append((offset + size, at, h[:16]))
            print("  %s at %d: %d bytes with its signature of %d" % (h[:16].split(b"\0")[0].decode(), at, offset + size, size), flush=True)
            at += offset + size
print("%s: %d bytes of contents; %d cache files, %d bytes" % (entry["version"], total, sum(1 for x in found if x[0]), sum(x[0] for x in found)))
