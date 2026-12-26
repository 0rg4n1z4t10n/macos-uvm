#!/usr/bin/env python3
"""apple-parts.py: where Apple serves the parts of the VM's macOS that recovery lacks. Prints names and sizes only: the files in the restore image, what its manifest calls them,
and Rosetta's packages in the software update catalog."""
import io
import lzma
import pathlib
import plistlib
import re
import struct
import sys
import urllib.request
import xml.etree.ElementTree
import zlib

HERE = pathlib.Path(__file__).resolve().parent
IMAGE = re.search(r'https://updates\.cdn-apple\.com/\S+?\.ipsw', (HERE / "../src/fetch.m").read_text())[0]
BUILD = re.search(r"_(\w+)_Restore", IMAGE)[1]
CATALOG = "https://swscan.apple.com/content/catalogs/others/index-%s-1.sucatalog"


def get(url, start=None, length=None):
    ask = urllib.request.Request(url)
    if start is not None:
        ask.add_header("Range", "bytes=%d-%d" % (start, start + length - 1))
    with urllib.request.urlopen(ask, timeout=60) as r:
        return r.read()


def size_of(url):
    with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as r:
        return int(r.headers["Content-Length"])


def entries():
    total = size_of(IMAGE)
    tail = get(IMAGE, total - 70000, 70000)
    at = tail.rfind(b"PK\x05\x06")
    count, size, start = struct.unpack("<HII", tail[at + 10:at + 20])
    where = tail.rfind(b"PK\x06\x07", 0, at)
    if where >= 0 and start == 0xFFFFFFFF or count == 0xFFFF:
        big = get(IMAGE, struct.unpack("<Q", tail[where + 8:where + 16])[0], 56)
        count, size, start = struct.unpack("<QQQ", big[32:56])
    listing, found, p = get(IMAGE, start, size), {}, 0
    for _ in range(count):
        way, packed, full, n, extra, note, offset = struct.unpack("<10xH8xIIHHH8xI", listing[p:p + 46])
        name, rest = listing[p + 46:p + 46 + n].decode(), listing[p + 46 + n:p + 46 + n + extra]
        while len(rest) >= 4:
            kind, length = struct.unpack("<HH", rest[:4])
            if kind == 1:
                wide = [struct.unpack("<Q", rest[k:k + 8])[0] for k in range(4, 4 + length, 8)]
                if full == 0xFFFFFFFF:
                    full = wide.pop(0)
                if packed == 0xFFFFFFFF:
                    packed = wide.pop(0)
                if offset == 0xFFFFFFFF:
                    offset = wide.pop(0)
            rest = rest[4 + length:]
        found[name] = (way, packed, full, offset)
        p += 46 + n + extra + note
    return found


def read(entry):
    way, packed, _, offset = entry
    n, extra = struct.unpack("<HH", get(IMAGE, offset + 26, 4))
    data = get(IMAGE, offset + 30 + n + extra, packed)
    return zlib.decompress(data, -15) if way else data


def fetch(name, to):
    """One stored part of the restore image, eight pieces at a time."""
    from concurrent.futures import ThreadPoolExecutor
    files = entries()
    for one in plistlib.loads(read(files["BuildManifest.plist"]))["BuildIdentities"]:
        if "vma2" in one["Info"].get("DeviceClass", "") and name in one["Manifest"]:
            way, packed, _, offset = files[one["Manifest"][name]["Info"]["Path"]]
            break
    assert not way
    n, extra = struct.unpack("<HH", get(IMAGE, offset + 26, 4))
    start, step = offset + 30 + n + extra, 32 << 20

    def piece(at):
        size = min(step, packed - at)
        for _ in range(3):
            try:
                data = get(IMAGE, start + at, size)
                if len(data) == size:
                    return at, data
            except OSError:
                pass
        raise OSError("a piece didn't come")

    with open(to, "wb") as out, ThreadPoolExecutor(8) as pool:
        for first in range(0, packed, 8 * step):
            for at, data in pool.map(piece, range(first, min(packed, first + 8 * step), step)):
                out.seek(at)
                out.write(data)


def packed_file(package, name):
    """One file of an installer package, which is a xar archive."""
    start, size = struct.unpack(">H2xQ", package[4:16])
    listing = xml.etree.ElementTree.fromstring(zlib.decompress(package[start:start + size]))
    for one in listing.iter("file"):
        if one.findtext("name") == name:
            at = start + size + int(one.findtext("data/offset"))
            data = package[at:at + int(one.findtext("data/length"))]
            return zlib.decompress(data) if "gzip" in one.find("data/encoding").get("style") else data
    return b""


def installed(payload):
    """What a package's payload puts on the disk: name, mode and size."""
    if payload[:2] == b"\x1f\x8b":
        payload = zlib.decompress(payload, 31)
    elif payload[:4] == b"pbzx":
        whole, at = b"", 12
        while at < len(payload):
            full, size = struct.unpack(">QQ", payload[at:at + 16])
            part = payload[at + 16:at + 16 + size]
            whole += part if size == full else lzma.decompress(part)
            at += 16 + size
        payload = whole
    at = 0
    while payload[at:at + 6] == b"070707":
        mode, n, size = int(payload[at + 18:at + 24], 8), int(payload[at + 59:at + 65], 8), int(payload[at + 65:at + 76], 8)
        name = payload[at + 76:at + 76 + n - 1].decode()
        if name == "TRAILER!!!":
            return
        yield name, mode, size
        at += 76 + n + size


def main():
    files = entries()
    for name, (_, _, full, _) in sorted(files.items(), key=lambda e: -e[1][2])[:40]:
        print("%7.0f MB  %s" % (full / 1e6, name))
    for one in plistlib.loads(read(files["BuildManifest.plist"]))["BuildIdentities"]:
        info = one["Info"]
        if "vma2" not in info.get("DeviceClass", "") or info.get("RestoreBehavior") != "Erase":
            continue
        print("==", info["DeviceClass"], info["Variant"])
        for name, part in sorted(one["Manifest"].items()):
            path = part.get("Info", {}).get("Path")
            if re.search("Cryptex|^OS$|Rosetta|SystemVolume", name) and path:
                print("  %-40s %7.0f MB  %s" % (name, files.get(path, (0, 0, 0))[2] / 1e6, path))
                if name == "Cryptex1,RosettaOS":
                    way, packed, _, offset = files[path]
                    n, extra = struct.unpack("<HH", get(IMAGE, offset + 26, 4))
                    end = get(IMAGE, offset + 30 + n + extra + packed - 512, 512)
                    print("    stored" if not way else "    packed", "disk image" if end[:4] == b"koly" else "another form")
        break
    for version in ["rosettaupdateauto", "27"]:
        try:
            products = plistlib.load(io.BytesIO(get(CATALOG % version)))["Products"]
        except OSError as bad:
            print("catalog %s: %s" % (version, bad))
            continue
        rosetta = {k: p for k, p in products.items() if any("Rosetta" in q.get("URL", "") for q in p.get("Packages", []))}
        print("catalog %s: %d products, %d with Rosetta" % (version, len(products), len(rosetta)))
        for key, p in rosetta.items():
            about = p.get("ExtendedMetaInfo", {})
            if BUILD in (about.get("BuildVersion"), about.get("ProductVersion")) or key == max(rosetta, key=lambda k: rosetta[k]["PostDate"]):
                print("  ", key, p["PostDate"].date(), about.get("ProductVersion"), about.get("BuildVersion"))
                for q in p["Packages"]:
                    print("     %7.1f MB  %s" % (q["Size"] / 1e6, q["URL"].rsplit("/", 1)[1]))
                    if BUILD == about.get("BuildVersion") and q["URL"].startswith("https://swcdn.apple.com/"):
                        for name, mode, size in installed(packed_file(get(q["URL"]), "Payload")):
                            print("       %o %9d  %s" % (mode, size, name))


if __name__ == "__main__":
    sys.exit(fetch(*sys.argv[1:]) if len(sys.argv) == 3 else main())
