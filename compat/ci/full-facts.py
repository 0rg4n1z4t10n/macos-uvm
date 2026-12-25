#!/usr/bin/env python3
"""full-facts.py VERSION: what a base with all of macOS would cost, from Apple's whole update of that version, read as it streams by: sizes of its
parts, and of the files in it by folder. Prints names and sizes only; nothing is kept.

The update's payloads (AssetData/payloadv2/payload.NNN) are pbzx around Apple's archive format: "YAA1" or "AA01", the header's size, then fields of
a three-letter key, a type and a value; the contents follow the header."""
import collections, concurrent.futures, json, lzma, multiprocessing, os, re, struct, sys, time, zipfile, io

here = os.path.dirname(os.path.abspath(__file__))
text = open(os.path.join(here, "base-from-zip.py")).read()
exec(compile(text[:text.index("\nz = zipfile")], "base-from-zip.py", "exec"))
version = sys.argv[1]
entry = next(e for e in json.load(open(os.path.join(here, "..", "recoveries.json")))["recoveries"] if version in (e["version"], e["build"]) and e.get("update"))
url, FIXED = entry["update"], {"1": 1, "2": 2, "4": 4, "8": 8, "F": 4, "G": 20, "H": 32, "I": 48, "J": 64, "S": 8, "T": 12, "*": 0}


def opened():
    return zipfile.ZipFile(io.BufferedReader(Remote(url), 1 << 20))


class Stream:
    """The unpacked bytes of a pbzx stream."""

    def __init__(self, f):
        self.f, self.b, self.at, self.kinds = f, b"", 0, collections.Counter()
        self.magic = f.read(4)
        if self.magic[:3] != b"pbz":
            raise ValueError("no pbzx: %r" % self.magic)
        f.read(8)

    def more(self):
        head = self.f.read(16)
        if len(head) < 16:
            return False
        n, packed = struct.unpack(">2Q", head)
        b = self.f.read(packed)
        self.kinds[b[:4] if n != packed else b"raw"] += 1
        if b[:6] == b"\xfd7zXZ\0":
            b = lzma.decompress(b)
        if len(b) != n:
            raise ValueError("a piece that isn't xz: %r" % b[:8])
        self.b, self.at = self.b[self.at:] + b, 0
        return True

    def read(self, n):
        while len(self.b) - self.at < n:
            if not self.more():
                return b""
        self.at += n
        return self.b[self.at - n:self.at]

    def skip(self, n):
        while len(self.b) - self.at < n:
            n -= len(self.b) - self.at
            self.at = len(self.b)
            if not self.more():
                raise ValueError("ends in a file")
        self.at += n


def fields(h):
    at, out, data = 0, {}, 0
    while at < len(h):
        key, kind = h[at:at + 3].decode("latin-1"), chr(h[at + 3])
        at += 4
        if kind in FIXED:
            out[key] = h[at:at + FIXED[kind]]
            at += FIXED[kind]
        elif kind == "P":
            n = struct.unpack_from("<H", h, at)[0]
            out[key] = h[at + 2:at + 2 + n]
            at += 2 + n
        elif kind in "ABC":
            size = {"A": 2, "B": 4, "C": 8}[kind]
            n = int.from_bytes(h[at:at + size], "little")
            out[key] = n
            data += n
            at += size
        else:
            raise ValueError("field %s of type %r" % (key, kind))
    return out, data


def payload(name):
    files, sizes, kinds, first, last = 0, collections.Counter(), collections.Counter(), None, None
    big, keys = [], collections.Counter()
    with opened().open(name) as f:
        s = Stream(f)
        while True:
            head = s.read(6)
            if not head:
                break
            if head[:4] not in (b"YAA1", b"AA01"):
                raise ValueError("%s: %r in place of an entry" % (name, head))
            h, data = fields(s.read(struct.unpack("<H", head[4:])[0] - 6))
            path = h.get("PAT", b"").decode("utf-8", "replace")
            kind = h.get("TYP", b"?").decode("latin-1")
            kinds[kind] += 1
            keys.update(h.keys())
            first, last = first or path, path or last
            n = h.get("DAT", 0) if isinstance(h.get("DAT", 0), int) else 0
            sizes[path] += n
            if n > 150 << 20:
                big.append((n, path))
            s.skip(data)
    return name, dict(sizes), dict(kinds), first, last, big, dict(keys), dict(s.kinds)


def mb(n):
    return "%.1f MB" % (n / 1e6)


started = time.time()
z = opened()
print("%s (%s): whole update %.2f GB" % (entry["version"], entry["build"], z.fp.raw.size / 1e9 if hasattr(z.fp, "raw") else 0))
groups = collections.Counter()
for i in z.infolist():
    p = i.filename.split("/")
    groups["/".join(p[:3 if p[0] == "AssetData" and len(p) > 3 else 2])] += i.file_size
for g, n in groups.most_common(14):
    print("  zip %12s %s" % (mb(n), g))
for i in z.infolist():
    if "image_patches/" in i.filename and i.file_size > 1e6:
        head = z.open(i).read(64)
        print("  image %12s %s%s" % (mb(i.file_size), i.filename.split("AssetData/", 1)[-1], "; %s, %s when unpacked" % (head[:8].decode("latin-1"), mb(struct.unpack_from("<Q", head, 16)[0])) if head[:6] == b"BXDIFF" else "; %r" % head[:8]))
names = sorted((i.filename for i in z.infolist() if re.search(r"payloadv2/payload\.\d+$", i.filename)), key=lambda n: -z.getinfo(n).file_size)
packed = sum(z.getinfo(n).file_size for n in names)
print("%d payloads, %s" % (len(names), mb(packed)), flush=True)
sizes, kinds, keys, pieces, spans, big = collections.Counter(), collections.Counter(), collections.Counter(), collections.Counter(), [], []
with concurrent.futures.ProcessPoolExecutor(os.cpu_count() + 1, multiprocessing.get_context("fork")) as pool:
    for name, s, k, first, last, b, ks, ps in pool.map(payload, names):
        sizes.update(s); kinds.update(k); keys.update(ks); pieces.update(ps); big += b
        spans.append((name.rsplit(".", 1)[1], z.getinfo(name).file_size, sum(s.values()), first, last, s))
print("read in %d s; unpacked %.2f GB, entries %s, fields %s, pieces %s" % (time.time() - started, sum(sizes.values()) / 1e9, kinds, dict(keys), dict(pieces)))
for depth, least in ((1, 0), (2, 20e6), (3, 100e6)):
    c = collections.Counter()
    for p, n in sizes.items():
        parts = p.split("/")
        if len(parts) >= depth:
            c["/".join(parts[:depth])] += n
    print("by %d folders: %s" % (depth, ", ".join("%s %s" % (p, mb(n)) for p, n in c.most_common(45) if n > least)))
print("large files: " + ", ".join("%s %s" % (p, mb(n)) for n, p in sorted(big, reverse=True)))
# An Intel Mac maps the x86_64h library cache; the payloads that hold only the others aren't needed.
other = re.compile(r"System/Library/dyld/(aot_shared_cache|dyld_shared_cache_(arm64e|x86_64(\.|$)))")
tools = re.compile(r"(bin|sbin|usr/(bin|sbin|lib|libexec|share/(zoneinfo|terminfo|locale))|System/Library/(dyld|KernelCollections/Boot.*|Extensions|Perl|Filesystems|OpenSSL|OpenDirectory|Security|CoreServices/(SystemVersion.plist|\.disk.*|launchservicesd|sharedfilelistd)))(/|$)")
images = [i for i in z.infolist() if re.search(r"image_patches/cryptex-(app|system-x86_64)$", i.filename)]
cryptex = sum(i.file_size for i in images)
for what, wanted in (("all", lambda p: True), ("command line", tools.match)):
    down = up = files = 0
    for _, size, _, _, _, s in spans:
        mine = [n for p, n in s.items() if n and wanted(p) and not other.match(p)]
        if mine:
            down, up, files = down + size, up + sum(mine), files + len(mine)
    print("COST %s %s, %s: %s to download (%s of it images for Intel), %d files of %s beside the images" % (entry["version"], entry["build"], what, mb(down + cryptex), mb(cryptex), files, mb(up)))
for i in images:
    print("  header of %s: %s" % (i.filename.rsplit("/", 1)[1], " ".join("%x" % n for n in struct.unpack("<15Q", z.open(i).read(128)[8:]))))
