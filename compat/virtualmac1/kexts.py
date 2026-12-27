"""The drivers on a build's system disk, and the list of those that Apple put into its first collection for a virtual Mac."""
import json, plistlib, re, struct
from apfs import File
from image import Image
from parts import im4p


def wanted():
    o = next(e for e in json.load(open("otas.json")) if e["build"] == "21A5248p")
    k, _ = im4p(Image(o["url"]).file("kernelcache.release.vma1"))
    p, want = 32, []
    for _ in range(struct.unpack_from("<I", k, 16)[0]):
        c, s = struct.unpack_from("<2I", k, p)
        if c == 0x80000035:
            want.append(k[p + struct.unpack_from("<I", k, p + 24)[0]:p + s].split(b"\0")[0].decode())
        p += s
    return [w for w in want if not w.startswith("com.apple.kernel")]


twice = []


def rank(v, d):
    """Of two drivers with one name, the one for Apple silicon counts, then the newer one."""
    head = File(v, v.find(d["exe"])[0]).read(0, 4096) if d["exe"] else b""
    return bool(arm64e(head)), [int(x) for x in re.findall(r"\d+", d["info"].get("CFBundleVersion", "0"))]


def drivers(v):
    """{identifier: {path, exe, info}} of all drivers in the volume."""
    have, todo = {}, ["/System/Library/Extensions"]
    while todo:
        at = todo.pop()
        for n in v.dir(v.find(at)[0]):
            if not n.endswith(".kext"):
                continue
            top = at + "/" + n
            d = v.dir(v.find(top)[0])
            base = top + "/Contents" if "Contents" in d else top
            inner = v.dir(v.find(base)[0])
            if "Info.plist" not in inner:
                continue
            i = plistlib.loads(v.open(base + "/Info.plist"))
            x = i.get("CFBundleExecutable")
            one = {"path": top, "exe": (base + "/MacOS/" if "MacOS" in inner else base + "/") + x if x else None, "info": i, "plist": base + "/Info.plist"}
            for q in [q for n, q in i.items() if n.startswith("IOKitPersonalities")]:
                for y in q.values():
                    y.setdefault("CFBundleIdentifier", i["CFBundleIdentifier"])
                    y["IOPersonalityPublisher"] = i["CFBundleIdentifier"]
            other = have.get(i.get("CFBundleIdentifier"))
            if other:
                twice.append((i["CFBundleIdentifier"], [(d["path"], rank(v, d), d["info"].get("OSBundleLibraries")) for d in (other, one)]))
            if not other or rank(v, one) > rank(v, other):
                have[i.get("CFBundleIdentifier")] = one
            if "PlugIns" in inner:
                todo.append(base + "/PlugIns")
    return have


def arm64e(b):
    """The part of a program for several processors that is for Apple silicon."""
    if b[:4] == b"\xca\xfe\xba\xbe":
        for i in range(struct.unpack_from(">I", b, 4)[0]):
            c, s, at, n, _ = struct.unpack_from(">5I", b, 8 + 20 * i)
            if c == 0x0100000C and s & 0xFF == 2:
                return b[at:at + n] or b"?"
        return None
    return b if len(b) >= 8 and struct.unpack_from("<I", b, 4)[0] == 0x0100000C else None
