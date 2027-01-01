#!/usr/bin/env python3
"""full11.py VERSION...: what Apple's restore images of macOS 11 name for the whole system, read over the network. Names, sizes and kinds only."""
import io
import json
import pathlib
import plistlib
import sys
import urllib.request
import zipfile

HERE = pathlib.Path(__file__).parent
WANT = ("OS", "SystemVolume", "StaticTrustCache", "BaseSystemTrustCache", "RestoreRamDisk", "BaseSystem")


class Remote(io.RawIOBase):
    def __init__(self, url):
        self.url, self.at = url, 0
        self.size = int(urllib.request.urlopen(urllib.request.Request(url, method="HEAD")).headers["Content-Length"])

    def seekable(self):
        return True

    def readable(self):
        return True

    def tell(self):
        return self.at

    def seek(self, to, whence=0):
        self.at = to + (0, self.at, self.size)[whence]
        return self.at

    def readinto(self, b):
        n = min(len(b), self.size - self.at)
        if n <= 0:
            return 0
        r = urllib.request.Request(self.url, headers={"Range": f"bytes={self.at}-{self.at + n - 1}"})
        d = urllib.request.urlopen(r).read()
        b[:len(d)] = d
        self.at += len(d)
        return len(d)


for version in sys.argv[1:]:
    one = next(r for r in json.load(open(HERE.parent / "releases.json")) if r["version"] == version and r.get("arch") != "x86_64")
    z = zipfile.ZipFile(io.BufferedReader(Remote("https://updates.cdn-apple.com/" + one["full"]["address"]), 1 << 20))
    manifest = plistlib.loads(z.read("BuildManifest.plist"))
    for i in manifest["BuildIdentities"]:
        info = i["Info"]
        print(version, info["DeviceClass"], info.get("RestoreBehavior"), info.get("Variant"))
        if info["DeviceClass"] != "j274ap" or info.get("RestoreBehavior") != "Erase":
            continue
        for name, part in sorted(i["Manifest"].items()):
            path = part.get("Info", {}).get("Path")
            if path and (name in WANT or "SystemVolume" in name or "Trust" in name):
                e = z.getinfo(path) if path in z.namelist() else None
                with z.open(path) as f:
                    head = f.read(4)
                print("  ", name, path, e and e.file_size, e and e.compress_type, head)
