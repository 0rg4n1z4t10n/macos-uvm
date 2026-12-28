#!/usr/bin/env python3
"""catalogue.py VERSION OUT: the apps that a macOS brings, in the full system and in its recovery, from Apple's own images: name, path, identifier, version, kind, the libraries that recovery lacks, the services and rights that they
name. Where the restore image is encrypted, the whole update is read; without one only the recovery, with the key that Apple's server gives to whoever asks (aea.py). Names only, into OUT/VERSION.json; counts to the log."""
import collections, concurrent.futures, json, os, plistlib, re, struct, subprocess, sys, tempfile, time, zipfile
from apfs import Disk, Volume
from image import Image
from look import open_disk, volume

FOLDERS = ["System/Applications", "Applications", "System/Library/CoreServices", "System/Installation/CDIS", "System/Library/PrivateFrameworks/../../../usr/share/none"][:4]
PLAIN = re.compile(r"(System/)?Applications/|System/Library/CoreServices/|System/Installation/CDIS/|System/Library/Launch(Daemons|Agents)/")
WANTED = re.compile(r"(?:(?:System/)?Applications|System/Library/CoreServices(?:/Applications)?|System/Installation/CDIS)/(?:[^/.]+/)?[^/]+\.app/(?:Contents/)?(?:Info\.plist$|MacOS/[^/]+$|[^/.]+$)|System/Library/Launch(?:Daemons|Agents)/[^/]+\.plist$")


class Folder:
    def __init__(self, root): self.root = root
    def list(self, p):
        try: return sorted(os.listdir(os.path.join(self.root, p)))
        except OSError: return []
    def read(self, p):
        try: return open(os.path.join(self.root, p), "rb").read()
        except OSError: return b""


class Apfs:
    def __init__(self, v): self.v = v
    def list(self, p):
        try: return sorted(self.v.dir(self.v.find("/" + p)[0]))
        except (FileNotFoundError, KeyError, NotADirectoryError): return []
    def read(self, p):
        try: return self.v.content(self.v.find("/" + p)[0])
        except (FileNotFoundError, KeyError): return b""


def thin(b):
    if b[:4] == b"\xca\xfe\xba\xbe":
        best = None
        for i in range(struct.unpack_from(">I", b, 4)[0]):
            c, s, at, n, _ = struct.unpack_from(">5I", b, 8 + 20 * i)
            if c == 0x0100000C: best = b[at:at + n]
        return best or b""
    return b if b[:4] == b"\xcf\xfa\xed\xfe" else b""


def program(b):
    """(libraries, weak ones, rights) of a program."""
    b, libs, weak, rights = thin(b), [], [], {}
    if not b: return libs, weak, rights
    p = 32
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        k, n = struct.unpack_from("<2I", b, p)
        if k in (0xC, 0x8000001F, 0x80000018): (weak if k == 0x80000018 else libs).append(b[p + struct.unpack_from("<I", b, p + 8)[0]:p + n].split(b"\0")[0].decode())
        if k == 0x1D:
            at, = struct.unpack_from("<I", b, p + 8)
            for i in range(struct.unpack_from(">I", b, at + 8)[0]):
                q = at + struct.unpack_from(">I", b, at + 16 + 8 * i)[0]
                if b[q:q + 4] == b"\xfa\xde\x71\x71":
                    try: rights = plistlib.loads(b[q + 8:q + struct.unpack_from(">I", b, q + 4)[0]])
                    except Exception: rights = {"?": True}
        p += n
    return libs, weak, rights


def yes(v): return v in (True, 1, "1", "YES", "true")


def apps(s):
    out = []
    def one(p):
        info = s.read(p + "/Contents/Info.plist"); flat = not info; info = info or s.read(p + "/Info.plist")
        try: d = plistlib.loads(info)
        except Exception: return
        x = d.get("CFBundleExecutable")
        if not x: return
        libs, weak, rights = program(s.read(p + ("/" if flat else "/Contents/MacOS/") + x))
        services = sorted({n for k, v in rights.items() if "mach-lookup" in k and isinstance(v, list) for n in v if isinstance(n, str)})
        out.append({"name": p.split("/")[-1][:-4], "path": "/" + p, "id": d.get("CFBundleIdentifier", ""), "version": str(d.get("CFBundleShortVersionString", "")), "build": str(d.get("CFBundleVersion", "")),
                    "kind": "background" if yes(d.get("LSBackgroundOnly")) else "agent" if yes(d.get("LSUIElement")) else "app", "libraries": sorted(set(libs)), "weak": sorted(set(weak)), "services": services, "rights": sorted(rights)})
    for f in FOLDERS:
        for n in s.list(f):
            if n.endswith(".app"): one(f + "/" + n)
            elif "." not in n and (not f.endswith("CoreServices") or n == "Applications"):
                for m in s.list(f + "/" + n):
                    if m.endswith(".app"): one(f + "/" + n + "/" + m)
    return out


def jobs(s):
    """{service name: job} of the launchd files."""
    out, count = {}, 0
    for f in ("System/Library/LaunchDaemons", "System/Library/LaunchAgents"):
        for n in s.list(f):
            try: d = plistlib.loads(s.read(f + "/" + n))
            except Exception: continue
            count += 1
            for m in d.get("MachServices", {}) if isinstance(d.get("MachServices"), dict) else (): out[m] = d.get("Label", n)
    return out, count


def cached(vol):
    """The libraries of the disk's own library cache."""
    from apfs import File
    for p in ("/System/Library/dyld/dyld_shared_cache_arm64e", "/System/Library/Caches/com.apple.dyld/dyld_shared_cache_arm64e"):
        try: f = File(vol, vol.find(p)[0])
        except (FileNotFoundError, KeyError): continue
        h = f.read(0, 0x1C8); at, n = struct.unpack_from("<2I", h, 24)
        if not n: at, n = struct.unpack_from("<2I", h, 0x1C0)
        d, out = f.read(at, 32 * n), set()
        names = [struct.unpack_from("<I", d, 32 * i + 24)[0] for i in range(n)]
        lo, hi = min(names), max(names) + 1024; b = f.read(lo, min(hi, f.size) - lo)
        return {b[x - lo:b.index(b"\0", x - lo)].decode() for x in names}
    return set()


def from_update(url, folder, everything):
    here = os.path.dirname(os.path.abspath(__file__))
    import multiprocessing, update11
    whole = update11.whole
    whole.SMALL = WANTED
    remote = whole.cache.Remote(url); z = zipfile.ZipFile(remote)
    names = [n for n in z.namelist() if re.search(r"payloadv2/payload\.\d+$", n)]
    with concurrent.futures.ThreadPoolExecutor(16) as many: first = list(many.map(lambda n: whole.first_name(z, remote, n), names))
    order = sorted(zip(first, names)); keep = []
    # Each part goes on where the one before it, by name, ends; not so in 13 and 14.
    for i, (a, n) in enumerate(order):
        b = order[i + 1][0] if i + 1 < len(order) else "~"
        if whole.OTHERS.match(a): continue
        if everything or PLAIN.match(a) or PLAIN.match(b) or any(a <= w <= b for w in ("Applications/", "System/Applications/", "System/Library/CoreServices/", "System/Library/LaunchAgents/", "System/Library/LaunchDaemons/", "System/Installation/CDIS/")): keep.append(n)
    print("  update: %d of %d parts, %.1f GB" % (len(keep), len(names), sum(z.getinfo(n).file_size for n in keep) / 1e9), flush=True)
    os.makedirs(folder); got = collections.Counter()
    with concurrent.futures.ProcessPoolExecutor(os.cpu_count(), multiprocessing.get_context("fork")) as pool:
        for r in pool.map(update11.one, [(url, n, os.path.abspath(folder), True, True, False) for n in keep]): got[len(r[0]) > 0] += 1
    print("  parts with something:", got[True], flush=True)
    return Folder(folder)


def sealed_disk(im, name):
    """The disk image inside an encrypted archive. How long it is shows where reading ends."""
    from aea import Covered
    h = im.part(im.files[name][3], 30); c = Covered(im.part, im.files[name][3] + 30 + sum(struct.unpack_from("<2H", h, 26)))
    if c.read(0, 4096)[32:36] == b"NXSB": return c
    lo, hi = 0, 16 << 30
    while hi - lo > 1:
        m = (lo + hi) // 2
        try: c.read(m, 1); lo = m
        except ValueError: hi = m
    print("  a disk image of %d bytes, end %r" % (hi, c.read(hi - 512, 4)), flush=True)
    return Disk(c.read, 0, hi)


def main():
    version, out = sys.argv[1:3]; t = time.time()
    e = next((e for e in json.load(open("images.json")) if e["version"] == version), None)
    here = os.path.dirname(os.path.abspath(__file__))
    updates = {x["version"]: x["update"] for x in json.load(open(os.path.join(here, "..", "recoveries.json")))["recoveries"] if x.get("update")}
    d, extra = tempfile.mkdtemp(), []
    major = int(version.split(".")[0])
    if version not in updates:
        full_apps, full_jobs, count = [], {}, 0
        print("## %s full: no update that can be read" % version, flush=True)
    elif e and major == 12:
        _, im, v = volume(e["build"]); full = Apfs(v); full_apps = apps(full); full_jobs, count = jobs(full)
    else:
        full = from_update(updates[version], os.path.join(d, "full"), 13 <= major <= 15); full_apps = apps(full); full_jobs, count = jobs(full)
    for a in extra: a["path"] = "/System/Cryptexes/App" + a["path"]
    have = {a["id"] for a in full_apps}
    full_apps += [a for a in extra if a["id"] not in have]
    print("## %s full: %d apps with a window of their own, %d agents, %d in the background; %d launchd jobs, %d services; %.0f s" % (version, *(sum(a["kind"] == k for a in full_apps) for k in ("app", "agent", "background")), count, len(full_jobs), time.time() - t), flush=True)

    rec, rec_jobs, rec_count, libs = [], {}, 0, set()
    try:
        if version not in updates:
            im = Image(e["url"]); ids = plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]
            name = next(i["Manifest"]["BaseSystem"]["Info"]["Path"] for i in ids if i["Info"]["DeviceClass"].lower() == "vma2macosap" and "BaseSystem" in i["Manifest"])
            v = Volume(sealed_disk(im, im.under + name))
        else:
            lst = os.path.join(d, "l.json"); json.dump([x for x in [e] if x and major <= 14] + [{"version": version, "build": "", "url": updates[version]}], open(lst, "w"))
            r = subprocess.run([sys.executable, os.path.join(here, "..", "arm64", "recovery.py"), lst, version, os.path.join(d, "r.dmg")], capture_output=True, text=True, cwd=here)
            print("  recovery:", (r.stdout.strip() or r.stderr.strip()[-300:])[:300], flush=True)
            b = open(os.path.join(d, "r.dmg"), "rb").read(); v = Volume(Disk(lambda at, n: b[at:at + n], 0, len(b)))
        s = Apfs(v)
        rec = apps(s); rec_jobs, rec_count = jobs(s); libs = cached(v)
        print("## %s recovery: %s; %d launchd jobs, %d services, %d libraries in its cache" % (version, ", ".join("%s (%s)" % (a["name"], a["kind"]) for a in rec), rec_count, len(rec_jobs), len(libs)), flush=True)
        for a in full_apps:
            lacks = lambda l: [x for x in l if x.startswith("/") and x not in libs]
            a["recovery lacks"] = lacks(a["libraries"]); a["recovery lacks, weak"] = lacks(a["weak"]); a["services recovery lacks"] = [x for x in a["services"] if x in full_jobs and x not in rec_jobs]
        ids = {a["id"] for a in rec}
        for a in full_apps: a["in recovery"] = a["id"] in ids
    except Exception as x: print("  recovery not read:", repr(x)[:300], flush=True)
    for a in full_apps + rec: a["library count"] = len(a.pop("libraries")) + len(a.pop("weak"))
    os.makedirs(out, exist_ok=True)
    json.dump({"version": version, "full": full_apps, "recovery": rec, "services only in full": len(set(full_jobs) - set(rec_jobs))}, open(os.path.join(out, version + ".json"), "w"), indent=0, sort_keys=True)
    if libs:
        c = collections.Counter(len(a["recovery lacks"]) for a in full_apps if a["kind"] == "app")
        print("## %s: apps by number of directly linked libraries that recovery lacks:" % version, sorted(c.items())[:30], flush=True)


if __name__ == "__main__": main()
