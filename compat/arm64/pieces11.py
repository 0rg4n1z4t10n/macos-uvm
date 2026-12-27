#!/usr/bin/env python3
"""pieces11.py VERSION LIST PARTS (or =PATTERN in place of LIST, for the files whose path it fits): how little of a whole update has to be read for the A12Z's kernel and the drivers of LIST. Each archive is packed in pieces that can be read alone. PARTS is update11.py's list.
Prints the plan that uvm-fetch-old reads: "piece N PAYLOAD AT PACKED SIZE" and "file PATH FIRST-PIECE OFFSET SIZE SHA256", a file's bytes lying in its first piece at OFFSET and in the pieces after it. Numbers, names and hashes only."""
import concurrent.futures, hashlib, json, lzma, os, re, struct, sys
from update11 import whole, zipfile

KERNEL = "System/Library/Kernels/kernel.release.t8020"


def needed(path, drivers):
    """What the linker reads of a driver: what it says of itself, and its program."""
    if isinstance(drivers, str):
        return re.search(drivers, path)
    if path == KERNEL:
        return True
    p = path.removeprefix("System/Library/Extensions/")
    top = p.rpartition(".kext/")[0] + ".kext"
    rest = p[len(top) + 1:].removeprefix("Contents/")
    return p != path and top in drivers and (rest == "Info.plist" or rest.startswith("MacOS/") or "/" not in rest and rest != "version.plist" and not p.startswith(top + "/Contents/"))


def look(job):
    url, name, drivers = job
    remote = whole.cache.Remote(url)
    z = zipfile.ZipFile(remote)
    info = z.getinfo(name)
    b = z.read(name)
    each, p, start, packed, places, raw = struct.unpack_from(">Q", b, 4)[0], 12, [0], [], [], bytearray()
    while p < len(b):
        size, n = struct.unpack_from(">2Q", b, p)
        d = b[p + 16:p + 16 + n]
        raw += lzma.decompress(d) if d[:6] == b"\xfd7zXZ\0" else d
        start.append(len(raw)), packed.append(n), places.append(p + 16)
        p += 16 + n
    at, want, files = 0, set(), []
    while at < len(raw):
        n, = struct.unpack_from("<H", raw, at + 4)
        h, blobs = whole.header(bytes(raw[at + 6:at + n]))
        end, path = at + n + sum(s for _, s in blobs), h.get("PAT", "")
        if chr(h["TYP"]) == "F" and needed(path, drivers):
            data = at + n
            for key, size in blobs:
                if key == "DAT":
                    want.update(range(data // each, (data + size - 1) // each + 1))
                    files.append((path, data // each, data % each, size, hashlib.sha256(raw[data:data + size]).hexdigest()))
                data += size
        at = end
    return name.rsplit("/", 1)[-1], info.compress_type, len(packed), {i: (places[i], packed[i], start[i + 1] - start[i]) for i in sorted(want)}, files


if __name__ == "__main__":
    url, drivers = whole.address(sys.argv[1]), sys.argv[2][1:] if sys.argv[2][0] == "=" else {l.split()[1] for l in open(sys.argv[2])}
    names = sorted({n for path, (n, _) in json.load(open(sys.argv[3])).items() if needed(path, drivers)})
    total = count = files = 0
    with concurrent.futures.ProcessPoolExecutor(2) as pool:
        for name, method, n, pieces, found in pool.map(look, [(url, n, drivers) for n in names]):
            if method:
                sys.exit(name + " is packed again in the zip")
            number = {i: count + k for k, i in enumerate(pieces)}
            count += len(pieces)
            for i, (place, size, raw) in pieces.items():
                print("piece", number[i], name, place, size, raw)
                total += size
            for path, i, offset, size, sha in found:
                print("file", path, number[i], offset, size, sha)
            files += len(found)
    print(f"# {count} pieces, {total / 1e6:.0f} MB, {files} files")
