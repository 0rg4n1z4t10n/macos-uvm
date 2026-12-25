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
        b += piece
        while True:
            i = b.find(b"dyld_v1 ", max(0, at - base))
            if i < 0 or i + 0x200 > len(b):
                break
            h, place = b[i:i + 0x200], base + i
            offset, size = struct.unpack_from("<2Q", h, 0x28)
            if h[8:15].strip() not in (b"x86_64h", b"x86_64") or not 0 < size < 1 << 28 or offset > 1 << 32:
                at = place + 8
                continue
            if place != at:
                print("  %d bytes of other files" % (place - at))
            found.append(offset + size)
            print("  %s at %d: %d bytes with its signature of %d" % (h[:16].split(b"\0")[0].decode(), place, offset + size, size), flush=True)
            at = place + offset + size
        keep = max(0, min(len(b) - 0x200, max(at - base, len(b) - 0x200)))
        b, base = b[keep:], base + keep
print("%s: %d bytes of contents; %d cache files, %d bytes" % (entry["version"], total, len(found), sum(found)))
