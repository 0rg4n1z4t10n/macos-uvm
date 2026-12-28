"""The recovery disk in a restore image of macOS 11: its arm64e library cache and the names of its files."""
import os, plistlib, subprocess, tempfile


class Kept:
    """A file on this disk, read as lib11.py's Held reads one in Apple's image."""
    def __init__(self, path):
        self.f, self.size = open(path, "rb"), os.path.getsize(path)

    def read(self, at, n):
        self.f.seek(at)
        return self.f.read(n)

    def text(self, at):
        b = b""
        while b"\0" not in b:
            b += self.read(at + len(b), 256)
        return b[:b.index(b"\0")].decode("latin1")


def recovery(im):
    """(the library cache, [the disk's files])"""
    path = next(i["Manifest"]["BaseSystem"]["Info"]["Path"] for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]
                if i["Info"]["DeviceClass"].lower() == "j274ap" and "BaseSystem" in i["Manifest"])
    name = path if path in im.files else next(n for n in im.files if n.split("/")[-1] == path.split("/")[-1])
    d = tempfile.mkdtemp()
    with open(d + "/disk.dmg", "wb") as f:
        f.write(im.file(name))
    run = lambda *a: subprocess.run(a, capture_output=True, text=True).stdout
    run("7z", "x", "-y", "-o" + d + "/x", d + "/disk.dmg")
    disk = next((os.path.join(a, f) for a, _, fs in os.walk(d + "/x") for f in fs if f.endswith((".hfs", ".img", ".apfs"))), d + "/disk.dmg")
    run("7z", "x", "-y", "-o" + d + "/y", disk, "-r", "dyld_shared_cache_arm64e*")
    files = [l[53:].split("/", 1)[-1] for l in run("7z", "l", disk).splitlines() if len(l) > 53 and l[:2] == "20"]
    cache = next(os.path.join(a, f) for r in ("/y", "/x") for a, _, fs in os.walk(d + r) for f in fs if f == "dyld_shared_cache_arm64e")
    return Kept(cache), files
