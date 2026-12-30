#!/usr/bin/env python3
"""card.py VERSION LIBRARY COMPAT OUT: what old/card.c makes for a macOS 11 on Apple silicon out of Apple's files, on Linux, as the app does it on a Mac.
LIBRARY is old/card.c with what it needs, as a shared library. COMPAT is the folder compat of the branch about old versions, whose readers of whole updates are used here.
Writes the SHA-256 of the three files to OUT/VERSION.files, and for a version that comes only as a whole update the plan of the pieces to read, for old/fetch. Runs nothing of Apple's, and writes only names, places and checksums."""
import concurrent.futures, ctypes, hashlib, json, lzma, os, re, struct, subprocess, sys, time, types, zlib

version, library, compat, out = sys.argv[1:]
here = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(compat, "arm64"), os.path.join(compat, "whole")]
from image import Image
import liblzfse

BUNDLE = "/System/Library/Extensions/AppleParavirtGPUMetalIOGPUFamily.bundle"
FILES = [BUNDLE + "/Contents/MacOS/AppleParavirtGPUMetalIOGPUFamily", BUNDLE + "/Contents/Resources/libAppleParavirtCompilerPluginIOGPUFamily.dylib",
         "/System/Library/PrivateFrameworks/MetalSerializer.framework/Versions/A/MetalSerializer"]
CACHE = "/System/Library/dyld/dyld_shared_cache_arm64e"
READ = ctypes.CFUNCTYPE(ctypes.c_bool, ctypes.c_void_p, ctypes.c_uint64, ctypes.c_void_p, ctypes.c_size_t)
OPEN = ctypes.CFUNCTYPE(ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t)
c = ctypes.CDLL(library)
for name in ("udif_open", "volume_open", "volume_file_open"):
    getattr(c, name).restype = ctypes.c_void_p
c.volume_copy.restype, c.card_files.restype = ctypes.c_long, ctypes.c_bool


def unpacker(way):
    def one(to, size, data, n):
        try:
            b = way(ctypes.string_at(data, n))
        except Exception:
            return 0
        ctypes.memmove(to, b, min(size, len(b)))
        return len(b) if len(b) <= size else 0
    return OPEN(one)


keep = [unpacker(liblzfse.decompress), unpacker(lambda b: zlib.decompress(b, -15))]
ctypes.c_void_p.in_dll(c, "piece_lzfse").value = ctypes.cast(keep[0], ctypes.c_void_p).value
ctypes.c_void_p.in_dll(c, "piece_zlib").value = ctypes.cast(keep[1], ctypes.c_void_p).value
ADDRESS = {r["version"]: "https://updates.cdn-apple.com/" + r["recovery"]["address"] for r in json.load(open(os.path.join(here, "..", "releases.json"))) if r["arch"] == "arm64" and "address" in r["recovery"]}


def volume(v):
    im = Image(ADDRESS[v])
    m = __import__("plistlib").loads(im.file("BuildManifest.plist"))
    one = next(i for i in m["BuildIdentities"] if i["Info"]["DeviceClass"] == "j274ap" and i["Info"]["RestoreBehavior"] == "Erase")
    _, _, size, at = im.files[im.under + one["Manifest"]["OS"]["Info"]["Path"]]
    at += 30 + sum(struct.unpack_from("<2H", im.part(at, 30), 26))

    def read(_, a, to, n):
        ctypes.memmove(to, im.part(at + a, n), n)
        return True
    f = READ(read)
    keep.append(f)
    u = c.udif_open(f, None, ctypes.c_uint64(size))
    vol = c.volume_open(ctypes.cast(c.udif_read, ctypes.c_void_p), ctypes.c_void_p(u))
    assert vol, "the system in Apple's image can't be read"
    return im, ctypes.c_void_p(vol)


def finish(to, read, ctx):
    why = ctypes.create_string_buffer(200)
    ok = c.card_files(to.encode(), read, ctx, why)
    assert ok, why.value.decode()
    return [hashlib.sha256(open(to + f, "rb").read()).hexdigest() for f in FILES]


class Held:
    """The library cache for lifted.py, by READ(place, length)."""
    def __init__(self, read):
        self.way, self.got = read, {}

    def read(self, at, n):
        step, b = 1 << 16, b""
        for i in range(at // step, (at + n - 1) // step + 1):
            if i not in self.got:
                self.got[i] = self.way(i * step, step)
            b += self.got[i]
        return b[at % step:at % step + n]

    def text(self, at):
        b = b""
        while b"\0" not in b:
            b += self.read(at + len(b), 256)
        return b[:b.index(b"\0")].decode("latin1")


def compare(to, read):
    """Each lifted library against the cache, word by word, without old/lift.c's own reading."""
    sys.modules["look"], sys.modules["apfs"] = types.SimpleNamespace(volume=None), types.SimpleNamespace(File=None)
    import lifted
    cache = lifted.Cache(Held(read))
    old = "/System/Library/Extensions/AppleParavirtGPUMetal.bundle/Contents/Resources/libAppleParavirtCompilerPlugin.dylib"
    for f in FILES[1:]:
        _, n = lifted.check(cache, f if f in cache.images else old, open(to + f, "rb").read())
        print("the same as in the cache:", os.path.basename(f), n)


def from_image(to):
    lender = version if int(version.split(".")[1]) > 3 else "11.4"
    im, vol = volume(lender)
    os.makedirs(os.path.dirname(to + BUNDLE))
    assert c.volume_copy(vol, BUNDLE.encode(), (to + BUNDLE).encode()) > 0
    print("the bundle of", lender, "with", im.read >> 20, "MB read")
    if lender != version:
        im, vol = volume(version)
    f = c.volume_file_open(vol, CACHE.encode())
    assert f, "no library cache"
    sums = finish(to, ctypes.cast(c.volume_file_read, ctypes.c_void_p), ctypes.c_void_p(f))
    print(version, "read", im.read >> 20, "MB of its image")

    def read(at, n):
        b = ctypes.create_string_buffer(n)
        assert c.volume_file_read(ctypes.c_void_p(f), ctypes.c_uint64(at), b, ctypes.c_size_t(n))
        return b.raw
    compare(to, read)
    return sums


def open_piece(b):
    return lzma.decompress(b) if b[:6] == b"\xfd7zXZ\0" else b


def from_update(to):
    sys.argv[1:] = []
    from update11 import whole, zipfile
    import pieces11
    address = ADDRESS[version]
    update11 = os.path.join(compat, "arm64", "update11.py")
    subprocess.run([sys.executable, update11, address, "/tmp/drivers"], check=True, stdout=subprocess.DEVNULL)
    parts = json.load(open("/tmp/drivers.parts"))
    remote = whole.cache.Remote(address)
    z = zipfile.ZipFile(remote)
    plan, count = [], 0
    pattern = re.escape(BUNDLE[1:]) + "/"
    for name in sorted({n for p, (n, _) in parts.items() if re.match(pattern, p)}):
        base, method, _, pieces, files = pieces11.look((address, name, pattern))
        assert not method
        number = {i: count + k for k, i in enumerate(pieces)}
        count += len(pieces)
        plan += ["piece %d %s %d %d %d" % (number[i], base, *p) for i, p in pieces.items()]
        plan += ["file %s %d %d %d %s" % (p, number[i], at, size, sha) for p, i, at, size, sha in files]
    names = [n for n in z.namelist() if re.search(r"payloadv2/payload\.\d+$", n)]
    with concurrent.futures.ThreadPoolExecutor(16) as many:
        first = list(many.map(lambda n: whole.first_name(z, remote, n), names))
    for name in [n for n, f in zip(names, first) if "dyld" in f and f <= CACHE[1:]][::-1]:
        b = z.read(name)
        each, p, table = struct.unpack_from(">Q", b, 4)[0], 12, []
        while p < len(b):
            size, n = struct.unpack_from(">2Q", b, p)
            table.append((p + 16, n, size))
            p += 16 + n
        with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as many:
            raw = b"".join(many.map(lambda t: open_piece(b[t[0]:t[0] + t[1]]), table))
        at, found = 0, None
        while at < len(raw) and not found:
            n, = struct.unpack_from("<H", raw, at + 4)
            h, blobs = whole.header(raw[at + 6:at + n])
            data = at + n
            for key, size in blobs:
                if key == "DAT" and h.get("PAT") == CACHE[1:]:
                    found = data, size
                data += size
            at = data
        if found:
            break
    begin, size = found
    print("the cache lies in", name.rsplit("/", 1)[-1], "with", size, "bytes")
    touched = set()

    def build(to, read):
        """Only the pieces of the plan, each read alone, as the app does."""
        for l in plan:
            w = l.split()
            if w[0] == "file":
                d, i, a = b"", int(w[2]), int(w[3])
                while len(d) < int(w[4]):
                    d, i, a = d + read(i)[a:a + int(w[4]) - len(d)], i + 1, 0
                assert hashlib.sha256(d).hexdigest() == w[5]
                os.makedirs(os.path.dirname(to + "/" + w[1]), exist_ok=True)
                open(to + "/" + w[1], "wb").write(d)

    im, begins, got = Image(address), {}, {}

    def piece(i):
        if i not in got:
            w = next(l.split() for l in plan if l.startswith("piece %d " % i))
            n = "AssetData/payloadv2/" + w[2]
            if n not in begins:
                a = z.getinfo(n).header_offset
                begins[n] = a + 30 + sum(struct.unpack_from("<2H", im.part(a, 30), 26))
            got[i] = open_piece(im.part(begins[n] + int(w[3]), int(w[4])))
        return got[i]

    def whole_cache(_, a, d, n):
        if a + n > size:
            return False
        touched.update(range((begin + a) // each, (begin + a + n - 1) // each + 1))
        ctypes.memmove(d, raw[begin + a:begin + a + n], n)
        return True
    build(to + "/first", piece)
    f = READ(whole_cache)
    sums = finish(to + "/first", f, None)
    compare(to + "/first", lambda at, n: raw[begin + at:begin + min(at + n, size)])
    plan.append("cache %d" % size)
    for i in sorted(touched):
        a = max(begin, i * each)
        end = min(begin + size, i * each + table[i][2])
        plan.append("piece %d %s %d %d %d" % (count, name.rsplit("/", 1)[-1], *table[i]))
        plan.append("part %d %d %d %d" % (count, a - i * each, a - begin, end - a))
        count += 1
    held = {}

    def only_pieces(_, a, d, n):
        while n:
            for l in plan:
                w = l.split()
                if w[0] == "part" and int(w[3]) <= a < int(w[3]) + int(w[4]):
                    break
            else:
                return False
            some = min(n, int(w[3]) + int(w[4]) - a)
            o = int(w[2]) + a - int(w[3])
            ctypes.memmove(d, piece(int(w[1]))[o:o + some], some)
            a, d, n = a + some, d + some, n - some
        return True
    build(to + "/again", piece)
    f = READ(only_pieces)
    assert finish(to + "/again", f, None) == sums
    print(version, "again out of", count, "pieces alone, with", im.read >> 20, "MB read")
    open(os.path.join(out, "pieces-card-%s.txt" % version), "w").write("\n".join(plan) + "\n")
    return sums


if __name__ == "__main__":
    began, folder = time.time(), "/tmp/card"
    os.makedirs(folder)
    sums = (from_image if ADDRESS[version].endswith(".ipsw") else from_update)(folder)
    with open(os.path.join(out, version + ".files"), "w") as f:
        for p, s in zip(FILES, sums):
            print(version, p[1:], s, file=f)
    print(open(os.path.join(out, version + ".files")).read(), "in %.0f s" % (time.time() - began))
