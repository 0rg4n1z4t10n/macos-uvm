#!/usr/bin/env python3
"""full-facts.py VERSION: what a base with all of macOS would cost, from Apple's whole update of that version, read as it streams by: sizes of its
parts, and of the files in it by folder. Prints names and sizes only; nothing is kept."""
import collections, concurrent.futures, multiprocessing, os, re, struct, sys, time

from wholeupdate import entries, entry as known, opened

entry = known(sys.argv[1])
url = entry["update"]


def payload(name):
    files, sizes, kinds, first, last = 0, collections.Counter(), collections.Counter(), None, None
    big, keys = [], collections.Counter()
    with opened(url).open(name) as f:
        for h, kind, path, s in entries(f):
            kinds[kind] += 1
            keys.update(h.keys())
            first, last = first or path, path or last
            n = h.get("DAT", 0) if isinstance(h.get("DAT", 0), int) else 0
            sizes[path] += n
            if n > 150 << 20:
                big.append((n, path))
    return name, dict(sizes), dict(kinds), first, last, big, dict(keys), dict(s.kinds)


def mb(n):
    return "%.1f MB" % (n / 1e6)


started = time.time()
z = opened(url)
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
