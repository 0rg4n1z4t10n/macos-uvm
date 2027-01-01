#!/usr/bin/env python3
"""small-system.py URL: what Apple's small server system holds, from the open parts of its image: Apple's own list of the system's files, the kernels and the trust caches.
Reads single places over the network and prints names and sizes only."""
import collections
import importlib.util
import lzma
import pathlib
import plistlib
import re
import struct
import sys
import traceback
import urllib.parse
import urllib.request

here = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("parts", here / "apple-parts.py")
parts = importlib.util.module_from_spec(spec)
spec.loader.exec_module(parts)
parts.IMAGE = sys.argv[1]


def opened(packed):
    import liblzfse
    at = packed.find(b"bvx", 0, 400)
    return liblzfse.decompress(packed[at:]) if at >= 0 else packed


def chunks(data):
    """Apple's chunked archive, each chunk packed by itself."""
    import liblzfse
    at = data.find(b"pbz", 0, 400)
    if at < 0:
        return data
    out, p = [], at + 12
    while p + 16 <= len(data):
        full, size = struct.unpack(">QQ", data[p:p + 16])
        one = data[p + 16:p + 16 + size]
        if not size or len(one) < size:
            break
        out.append(one if size == full else lzma.decompress(one) if one[:1] == b"\xfd" else liblzfse.decompress(one))
        p += 16 + size
    return b"".join(out)


def entries_of(data):
    """An Apple Archive: what its entries say of themselves, and their content."""
    p = next((a for a in (data.find(b"AA01"), data.find(b"YAA1")) if a >= 0), -1)
    while 0 <= p < len(data) - 6 and data[p:p + 4] in (b"AA01", b"YAA1"):
        size = struct.unpack("<H", data[p + 4:p + 6])[0]
        q, end, facts, blobs = p + 6, p + size, {}, []
        while q < end:
            name, kind = data[q:q + 3].decode(), chr(data[q + 3])
            q += 4
            if kind in "1248":
                facts[name] = int.from_bytes(data[q:q + int(kind)], "little")
                q += int(kind)
            elif kind in "ABC":
                n = {"A": 2, "B": 4, "C": 8}[kind]
                blobs.append((name, int.from_bytes(data[q:q + n], "little")))
                q += n
            elif kind == "P":
                n = struct.unpack("<H", data[q:q + 2])[0]
                facts[name] = data[q + 2:q + 2 + n].decode(errors="replace")
                q += 2 + n
            elif kind in "FGHIJ":
                q += {"F": 4, "G": 20, "H": 32, "I": 48, "J": 64}[kind]
            elif kind in "ST":
                q += {"S": 8, "T": 12}[kind]
            elif kind != "*":
                raise ValueError("field " + kind)
        p, content = end, {}
        for name, n in blobs:
            content[name] = data[p:p + n]
            p += n
        yield facts, content


def listed(data):
    """Path, kind and size of everything in the list."""
    print("list: %d bytes, starts %r, archive at %d, mtree text at %d" % (len(data), data[:16], data.find(b"AA01"), data.find(b"mtree.txt")))
    text = b""
    for facts, content in entries_of(data):
        print("entry", facts, {k: len(v) for k, v in content.items()})
        if facts.get("PAT", "").endswith("mtree.txt"):
            text = content["DAT"]
    text = text.decode(errors="replace").replace("\\\n", " ").split("\n")
    print("sample:", [re.sub(r"\S*digest=\S+", "", t)[:160] for t in text[:5]])
    preset, at = {}, []
    for line in text:
        words = line.split()
        if not words or words[0][0] == "#":
            continue
        facts = dict(w.split("=", 1) for w in words[1:] if "=" in w)
        if words[0] == "/set":
            preset.update(facts)
            continue
        if words[0] == "..":
            at = at[:-1]
            continue
        facts = {**preset, **facts}
        name = re.sub(r"\\(\d{3})", lambda m: chr(int(m[1], 8)), words[0])
        if "/" in name:
            path = name
        else:
            path = "/".join(at + [name])
            if facts.get("type") == "dir":
                at = at + [name]
        if "type" in facts:
            yield "/" + path.lstrip("./"), facts["type"], int(facts.get("size", 0))


def files_of(path):
    return opened(parts.read(parts.entries_now[path]))


def system(path):
    all = list(listed(chunks(parts.read(parts.entries_now[path]))))
    kinds = collections.Counter(k for _, k, _ in all)
    print("## system: %s, %.0f MB in files" % (dict(kinds), sum(s for _, k, s in all if k == "file") / 1e6))

    def below(folder, depth, least):
        sizes, count = collections.Counter(), collections.Counter()
        for p, k, s in all:
            if p.startswith(folder) and k != "dir":
                one = "/".join(p[len(folder):].split("/")[:depth])
                sizes[one] += s
                count[one] += 1
        print("## below %s: %d" % (folder, len(sizes)))
        print("; ".join("%s %.1f MB" % (n, s / 1e6) + (" (%d)" % count[n] if count[n] > 1 else "") for n, s in sizes.most_common() if s >= least))

    below("/", 2, 0)
    below("/System/Library/", 1, 3e5)
    below("/System/Library/Caches/", 2, 0)
    below("/System/Cryptexes/", 3, 0)
    for folder, least in [("/usr/libexec/", 0), ("/usr/sbin/", 0), ("/usr/bin/", 0), ("/sbin/", 0), ("/bin/", 0), ("/usr/local/", 0), ("/System/Library/CoreServices/", 0), ("/System/Library/PrivateFrameworks/", 1e6), ("/System/Library/Frameworks/", 1e6)]:
        below(folder, 1, least)
    for folder in ["LaunchDaemons", "LaunchAgents", "LaunchAngels"]:
        names = sorted(p.rsplit("/", 1)[1].removesuffix(".plist") for p, k, _ in all if "/%s/" % folder in p and k != "dir")
        print("## %s: %d" % (folder, len(names)))
        print(" ".join(names))


def extensions(name, kernel):
    at = kernel.find(b"\xcf\xfa\xed\xfe")
    count, p, ids = struct.unpack("<I", kernel[at + 16:at + 20])[0], at + 32, []
    for _ in range(count):
        kind, size = struct.unpack("<II", kernel[p:p + 8])
        if kind == 0x80000035:
            n = struct.unpack("<I", kernel[p + 24:p + 28])[0]
            ids.append(kernel[p + n:p + size].split(b"\0")[0].decode())
        p += size
    print("## %s: %.1f MB open, %d parts" % (name, len(kernel) / 1e6, len(ids)))
    print(" ".join(sorted(ids)))


def key(path):
    """Who keeps the key of the encrypted system, and what its address answers."""
    _, _, _, offset = parts.entries_now[path]
    n, extra = struct.unpack("<HH", parts.get(parts.IMAGE, offset + 26, 4))
    head = parts.get(parts.IMAGE, offset + 30 + n + extra, 8192)
    size, p = struct.unpack("<I", head[8:12])[0], 12
    while p < 12 + size:
        n = struct.unpack("<I", head[p:p + 4])[0]
        name, value = head[p + 4:p + n].split(b"\0", 1)
        print("about", name.decode(), len(value))
        if name.endswith(b"key-url"):
            where = urllib.parse.urlparse(value.decode())
            print("key kept at", where.netloc)
        p += n


def attempt(what, *more):
    try:
        return what(*more)
    except Exception:
        traceback.print_exc(file=sys.stdout)


parts.entries_now = parts.entries()
manifest = plistlib.loads(parts.read(parts.entries_now["BuildManifest.plist"]))
one = next(b for b in manifest["BuildIdentities"] if b["Info"].get("DeviceClass", "").startswith("vresearch"))
path = {k: p["Info"]["Path"] for k, p in one["Manifest"].items() if p.get("Info", {}).get("Path")}
print("version", manifest.get("ProductVersion"), manifest.get("ProductBuildVersion"))
attempt(key, path["OS"])
attempt(system, path["Ap,SystemVolumeCanonicalMetadata"])
attempt(lambda: extensions("kernel of the VM", files_of(path["KernelCache"])))
for k in ["StaticTrustCache", "RestoreTrustCache"]:
    raw = files_of(path[k])
    at = next((a for a in range(len(raw) - 24) if raw[a:a + 4] in (b"\1\0\0\0", b"\2\0\0\0") and struct.unpack("<I", raw[a + 20:a + 24])[0] * 22 <= len(raw) < struct.unpack("<I", raw[a + 20:a + 24])[0] * 24 + 400), None)
    print("##", k, len(raw), "bytes,", at is not None and struct.unpack("<I", raw[at + 20:at + 24])[0], "programs")
