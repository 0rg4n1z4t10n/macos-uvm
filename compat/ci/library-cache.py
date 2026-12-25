#!/usr/bin/env python3
"""library-cache.py VERSION|BUILD|ADDRESS|FILE arm64e|x86_64h DIR: macOS's own library cache (dyld_shared_cache_ARCH and its parts) out of Apple's whole
update (com_apple_MobileAsset_MacSoftwareUpdate/*.zip, macOS 11 and later), read straight from Apple's server, only the ranges it needs.
A recovery system has a fifth of these libraries. VERSION and BUILD are looked up in compat/recoveries.json, so for others give the update's address.

  library-cache.py 15.8.5 arm64e caches/
  library-cache.py https://updates.cdn-apple.com/…/….zip arm64e caches/

DIR/cache.json then says what is there: sizes, SHA-256, UUIDs, and the hash of each part's signature (cdhash). Every page of every part is checked against that
signature, and with --no-check not. The files are Apple's: they stay on the Mac that fetched them, and out of repositories, logs, releases and registries.

Where the cache is: in 11 and 12 as files in the payloads. From 13 on in the contents of a disk image, image_patches/cryptex-system-ARCH, a "RIDIFF10" patch to
nothing: a header with the places of its three pbzx parts, the last of which holds the contents of the image's files one after another. The cache's parts
lie whole in it, each says itself how long it is, and the first one names the others by UUID.

Runs on macOS and Linux with nothing but Python 3.8; for macOS 27, whose updates are packed in another way (LZRAVEN), also with a C compiler (cc), for lzraven.c."""
import argparse, collections, concurrent.futures, ctypes, functools, hashlib, json, lzma, mmap, os, re, struct, subprocess, sys, tempfile, time, urllib.error, urllib.request, zipfile, zlib

HEAD = 0x200
SIGNERS = {
    "a2769aedf7dcfbcb644241029a9f1f42e02af2bbbc2d37956afbaa1ea8740888",  # T8012Mac-TssLive-ManifestKeyGlobal-RevB-DataCenter, by Apple X86 Secure Boot Root CA - G1
    "7c7e452fb32a05e361aa0fc0ff49127a38e52abad8151583a857855033dafd71",  # ZFF11-SDOM1-TssLive-ManifestKey-ExtraContent-Global-RevA-DataCenter, by Apple Extra Content Global Root CA - G1
    "06502d4015d2d8a01a46c8a33b727c7584dc54de47dd67a5ebeef8cc94c4f6e8",  # ZFF11-TssLive-ManifestKey-ExtraContent-DeviceClass-Global-RevA-DC, by the same
}


class Remote:
    """A file on a web server, or a local one, as a seekable file, and as a stream that is fetched in blocks ahead of its reader."""
    BLOCK, AHEAD = 8 << 20, 8

    def __init__(self, url):
        self.url, self.at, self.got = url, 0, 0
        if url.startswith("https://"):
            self.fd = None
            with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as r:
                self.size = int(r.headers["Content-Length"])
        else:
            self.fd = os.open(url, os.O_RDONLY)
            self.size = os.fstat(self.fd).st_size

    def range(self, start, end):
        if self.fd is not None:
            b = os.pread(self.fd, end - start, start)
        for tries in range(8 if self.fd is None else 0):
            try:
                with urllib.request.urlopen(urllib.request.Request(self.url, headers={"Range": "bytes=%d-%d" % (start, end - 1)}), timeout=60) as r:
                    if r.status != 206:
                        sys.exit("the server sends no parts of files")
                    b = r.read()
                if len(b) == end - start:
                    break
            except (OSError, EOFError) as e:
                if 400 <= getattr(e, "code", 500) < 500:
                    raise
            time.sleep(tries)
        else:
            if self.fd is None:
                raise OSError("no answer at byte %d" % start)
        self.got += len(b)
        return b

    def seekable(self):
        return True

    def tell(self):
        return self.at

    def seek(self, to, whence=0):
        self.at = to + (0, self.at, self.size)[whence]
        return self.at

    def read(self, n=-1):
        end = self.size if n is None or n < 0 else min(self.at + n, self.size)
        b = self.range(self.at, end) if end > self.at else b""
        self.at += len(b)
        return b

    def stream(self, start, end):
        with concurrent.futures.ThreadPoolExecutor(self.AHEAD) as pool:
            waiting = collections.deque()
            try:
                while start < end or waiting:
                    while start < end and len(waiting) < self.AHEAD:
                        waiting.append(pool.submit(self.range, start, min(start + self.BLOCK, end)))
                        start += self.BLOCK
                    yield waiting.popleft().result()
            finally:
                for w in waiting:
                    w.cancel()


class Reader:
    """Bytes of an iterator of blocks, by number."""

    def __init__(self, blocks):
        self.blocks, self.b, self.at = blocks, b"", 0

    def read(self, n):
        parts = []
        while n:
            if self.at == len(self.b):
                self.b, self.at = next((b for b in self.blocks if b), b""), 0
                if not self.b:
                    break
            part = self.b[self.at:self.at + n]
            parts.append(part)
            self.at += len(part)
            n -= len(part)
        return b"".join(parts)


def unpack(b, n):
    b = lzma.decompress(b) if b[:6] == b"\xfd7zXZ\0" else b
    if len(b) != n:
        raise ValueError("a piece has another size")
    return b


@functools.lru_cache(None)
def lzraven():
    with tempfile.TemporaryDirectory() as d:
        subprocess.run(["cc", "-O3", "-shared", "-fPIC", "-o", d + "/lzraven.so", os.path.join(os.path.dirname(os.path.abspath(__file__)), "lzraven.c")], check=True)
        f = ctypes.CDLL(d + "/lzraven.so").lzraven
    f.restype, f.argtypes = ctypes.c_long, [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t]
    return f


def unravel(b, n):
    if len(b) == n:
        return b
    out = ctypes.create_string_buffer(n)
    done = lzraven()(out, n, b, len(b))
    if done != n:
        raise ValueError("a piece of the update doesn't unpack: %d" % done)
    return out.raw


def pbzx(r, pool):
    """The unpacked pieces of a pbzx (xz) or pbzm (LZRAVEN) stream."""
    head = r.read(12)
    unpack = {b"pbzx": globals()["unpack"], b"pbzm": unravel}.get(head[:4])
    if not unpack:
        raise ValueError("packed in another way: %s, then %s" % (head.hex(" "), r.read(48).hex(" ")))
    waiting, more = collections.deque(), True
    while more or waiting:
        while more and len(waiting) < 2 * (os.cpu_count() or 4):
            head = r.read(16)
            more = len(head) == 16
            if more:
                n, packed = struct.unpack(">2Q", head)
                waiting.append(pool.submit(unpack, r.read(packed), n))
        if waiting:
            yield waiting.popleft().result()


def described(h):
    """What the start of a cache file says of itself, or None."""
    if h[:7] != b"dyld_v1":
        return None
    offset, size = struct.unpack_from("<2Q", h, 0x28)
    first = struct.unpack_from("<I", h, 0x10)[0]
    if not 0 < size < 1 << 28 or not 0 < offset < 1 << 33 or first < 0x100:
        return None
    long = first > 0x190
    return {"arch": h[7:16].split(b"\0")[0].decode("latin-1").strip(), "uuid": h[0x58:0x68].hex(), "size": offset + size, "platform": struct.unpack_from("<I", h, 0xd8)[0],
            "subs": struct.unpack_from("<2I", h, 0x188) if long else (0, 0), "symbols": h[0x190:0x1a0].hex() if first > 0x1a0 else "", "named": first > 0x1c8}


class Collector:
    """Takes the parts of one cache out of a stream in which they lie among other files."""

    def __init__(self, folder, arch):
        self.folder, self.arch, self.parts, self.wanted, self.out, self.left, self.b = folder, arch, {}, None, None, 0, b""

    def feed(self, piece):
        """False once all is there."""
        b, at = self.b + piece if self.b else piece, 0
        while True:
            if self.left:
                part = memoryview(b)[at:at + self.left]
                if self.out:
                    self.out.write(part)
                at += len(part)
                self.left -= len(part)
                if self.left:
                    self.b = b""
                    return True
                if self.out:
                    self.out.close()
                    self.out = None
                    if self.complete():
                        return False
            i = b.find(b"dyld_v1", at)
            if i < 0:
                self.b = b[max(at, len(b) - 6):]
                return True
            if i + HEAD > len(b):
                self.b = b[i:]
                return True
            d = described(b[i:i + HEAD])
            if not d:
                at = i + 7
                continue
            at, self.left = i, d["size"]
            if d["arch"] == self.arch and d["platform"] in (0, 1):
                d["file"] = os.path.join(self.folder, d["uuid"] + ".part")
                self.parts[d["uuid"]] = d
                self.out = open(d["file"], "wb")

    def complete(self):
        if self.wanted is None:
            for d in self.parts.values():
                at, count = d["subs"]
                if count:
                    with open(d["file"], "rb") as f:
                        f.seek(at)
                        size = 56 if d["named"] else 24
                        table = f.read(size * count)
                    self.wanted = {d["uuid"]: ""}
                    for n in range(count):
                        name = table[n * size + 24:(n + 1) * size].split(b"\0")[0].decode() if d["named"] else ".%d" % (n + 1)
                        self.wanted[table[n * size:n * size + 16].hex()] = name
                    if not all(re.fullmatch(r"[.\w]*", n) for n in self.wanted.values()):
                        raise ValueError("the cache names its parts in another way")
                    if d["symbols"].strip("0"):
                        self.wanted[d["symbols"]] = ".symbols"
        return self.wanted is not None and set(self.wanted) <= set(self.parts)


def fields(h):
    """An entry's header in Apple's archives: three-letter keys, each with a type and a value."""
    fixed, at, out, data = {"1": 1, "2": 2, "4": 4, "8": 8, "F": 4, "G": 20, "H": 32, "I": 48, "J": 64, "S": 8, "T": 12, "*": 0}, 0, {}, 0
    while at < len(h):
        key, kind, at = h[at:at + 3].decode("latin-1"), chr(h[at + 3]), at + 4
        if kind in fixed:
            at += fixed[kind]
        elif kind == "P":
            n = struct.unpack_from("<H", h, at)[0]
            out[key], at = h[at + 2:at + 2 + n].decode("utf-8", "replace"), at + 2 + n
        elif kind in "ABC":
            size = 2 << "ABC".index(kind)
            out[key], at = int.from_bytes(h[at:at + size], "little"), at + size
            data += out[key]
        else:
            raise ValueError("field %s of type %r" % (key, kind))
    return out, data


def contents(z, remote, name, skip=0, most=None):
    """A file of the zip in blocks, from byte SKIP on, fetched ahead; or only what the first MOST bytes on the server hold."""
    i = z.getinfo(name)
    n, m = struct.unpack("<2H", remote.range(i.header_offset + 26, i.header_offset + 30))
    start = i.header_offset + 30 + n + m
    end = start + min(i.compress_size, most or i.compress_size)
    if i.compress_type == zipfile.ZIP_STORED:
        yield from [remote.range(start, end)] if most else remote.stream(start + skip, end)
        return
    d = zlib.decompressobj(-15)
    for b in [remote.range(start, end)] if most else remote.stream(start, end):
        b = d.decompress(b)
        yield b[skip:]
        skip = max(0, skip - len(b))


def from_payloads(z, remote, arch, folder, pool):
    """macOS 11 and 12: files of their own in the payloads, from 12 on one to a payload."""
    file = re.compile(r"System/Library/dyld/(dyld_shared_cache_%s(\.\w+)?)$" % arch)
    names = sorted((n for n in z.namelist() if re.search(r"payloadv2/payload\.\d+$", n)), key=lambda n: -z.getinfo(n).file_size)

    def begins(name):
        b = b"".join(contents(z, remote, name, most=64 << 10))
        d = lzma.LZMADecompressor()
        b = d.decompress(b[28:], 4096) if b[28:34] == b"\xfd7zXZ\0" else b[28:28 + 4096]
        return name, fields(b[6:struct.unpack_from("<H", b, 4)[0]])[0].get("PAT", "")
    with concurrent.futures.ThreadPoolExecutor(16) as many:
        firsts = list(many.map(begins, names))
    alone = [(p, n) for p, n in firsts if "/dyld/" in n]
    took = []
    for name, _ in [x for x in alone if file.match(x[1])] or firsts:
        blocks = contents(z, remote, name)
        r = Reader(pbzx(Reader(blocks), pool))
        while True:
            head = r.read(6)
            if not head:
                break
            h, data = fields(r.read(struct.unpack("<H", head[4:])[0] - 6))
            m = file.match(h.get("PAT", ""))
            out = open(os.path.join(folder, m[1]), "wb") if m and "DAT" in h else None
            while data:
                b = r.read(min(data, 4 << 20))
                if not b:
                    raise ValueError("a payload ends in a file")
                if out:
                    out.write(b)
                data -= len(b)
            if out:
                out.close()
                took.append(m[1])
                if alone:
                    break
        blocks.close()
        if took and not alone:
            break
    return took


def from_image(z, remote, name, arch, folder, pool):
    head = next(contents(z, remote, name, most=62))
    if head[:8] != b"RIDIFF10":
        sys.exit("an image of another form: %r" % head[:8])
    blocks = contents(z, remote, name, skip=struct.unpack_from("<Q", head, 46)[0])
    it = Collector(folder, arch)
    for piece in pbzx(Reader(blocks), pool):
        if not it.feed(piece):
            break
    blocks.close()
    if not it.complete():
        sys.exit("the cache isn't whole in there: %s" % json.dumps([{k: d[k] for k in ("arch", "platform", "size")} for d in it.parts.values()]))
    took = []
    for uuid, d in it.parts.items():
        if uuid not in it.wanted:
            os.remove(d["file"])
            continue
        took.append("dyld_shared_cache_" + arch + it.wanted[uuid])
        os.replace(d["file"], os.path.join(folder, took[-1]))
    return took


def checked(path):
    """A part's SHA-256, and the hash of its code directory after every page was compared with it."""
    with open(path, "rb") as f, mmap.mmap(f.fileno(), 0, prot=mmap.PROT_READ) as m:
        offset, size = struct.unpack_from("<2Q", m, 0x28)
        magic, _, count = struct.unpack_from(">3I", m, offset)
        if magic != 0xfade0cc0 or offset + size != len(m):
            raise ValueError("%s has no signature at its end" % path)
        slots = [struct.unpack_from(">2I", m, offset + 12 + 8 * i) for i in range(count)]
        at = offset + next(o for t, o in slots if t == 0)
        _, length, _, _, hashes, _, _, code, limit = struct.unpack_from(">9I", m, at)
        width, kind, _, shift = struct.unpack_from("4B", m, at + 36)
        algorithm = {1: "sha1", 2: "sha256", 3: "sha256", 4: "sha384"}[kind]
        if limit != offset:
            raise ValueError("%s: its signature covers %d of %d bytes" % (path, limit, offset))
        view = memoryview(m)
        try:
            for n in range(code):
                page = view[n << shift:min((n + 1) << shift, limit)]
                right = hashlib.new(algorithm, page).digest()[:width] == view[at + hashes + n * width:at + hashes + (n + 1) * width]
                page.release()
                if not right:
                    raise ValueError("%s: page %d isn't the one that was signed" % (path, n))
            whole = hashlib.sha256(view).hexdigest()
            directory = hashlib.new(algorithm, view[at:at + length]).hexdigest()[:40]
        finally:
            view.release()
    return whole, directory


def der(b, at=0):
    """(tag, start of the value, end) of the DER element at AT."""
    tag, at = b[at], at + 1
    if tag & 31 == 31:
        while b[at] & 128:
            at += 1
        at += 1
    n, at = b[at], at + 1
    if n & 128:
        k = n & 127
        n, at = int.from_bytes(b[at:at + k], "big"), at + k
    return tag, at, at + n


def inside(b, at, end):
    """The elements in a DER value, whole."""
    found = []
    while at < end:
        stop = der(b, at)[2]
        found.append(b[at:stop])
        at = stop
    return found


def by_apple(manifest, signers=SIGNERS):
    """What a manifest (im4m) signs, if the key of Apple's that signs those for Intel Macs did."""
    _, at, end = der(manifest)
    name, _, body, signature, certificates = inside(manifest, at, end)
    _, at, end = der(certificates)
    certificate = inside(certificates, at, end)[0]
    if name[2:] != b"IM4M" or hashlib.sha256(certificate).hexdigest() not in signers:
        raise ValueError("signed by somebody else: " + hashlib.sha256(certificate).hexdigest())
    _, at, end = der(certificate)
    _, at, end = der(inside(certificate, at, end)[0])
    key = next(x for x in inside(certificate[der(certificate)[1]:], at, end) if bytes.fromhex("06092a864886f70d010101") in x[:32])
    _, at, end = der(key)
    bits = inside(key, at, end)[1]
    _, at, end = der(bits)
    _, at, end = der(bits, at + 1)
    n, e = (int.from_bytes(x[der(x)[1]:], "big") for x in inside(bits, at, end))
    mark = int.from_bytes(signature[der(signature)[1]:], "big")
    length = (n.bit_length() + 7) // 8
    right = bytes.fromhex("3041300d060960864801650304020205000430") + hashlib.sha384(body).digest()
    if pow(mark, e, n).to_bytes(length, "big") != b"\0\1" + b"\xff" * (length - len(right) - 3) + b"\0" + right:
        raise ValueError("the signature doesn't fit")
    return body


def vouched(z, parts, intel):
    """Compares the parts with the trust cache, Apple's list of the hashes of what the image holds. For Intel Macs the update has Apple's signature on that list; for
    Apple silicon Apple signs it for each Mac on its own, at the time of the update, so there it only shows that the parts belong to this update."""
    hashes, there = [bytes.fromhex(p["cdhash"]) for p in parts.values()], False
    wrong = False
    for name in z.namelist():
        if not re.search(r"^AssetData/boot/Firmware/[^/]*\.trustcache$", name):
            continue
        b = z.read(name)
        if not all(h in b for h in hashes):
            continue
        there = True
        folder, file = name.rsplit("/", 1)
        # Since 13 the image has a manifest of its own; the one named after the list doesn't hold the list's hash there.
        manifests = [n for n in ("%s/Manifests/Boot/%s" % (folder, m) for m in ("Firmware/%s.x86legacyap.im4m" % file, "restore/cryptex1/apticket.x86legacyap.im4m")) if n in z.namelist()]
        if any(hashlib.sha384(b).digest() in by_apple(z.read(n)) for n in manifests):
            return "in the trust cache that Apple signed"
        wrong = wrong or bool(manifests) and intel
    if wrong:
        raise ValueError("the trust cache isn't the one that Apple signed")
    if not there:
        raise ValueError("the hashes aren't in the update's trust caches")
    return "in the update's trust cache, which has no signature"


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("source"), p.add_argument("arch", choices=("arm64e", "x86_64h", "x86_64")), p.add_argument("dir")
    p.add_argument("--no-check", action="store_true", help="don't compare the pages with their signature")
    a = p.parse_args()
    url, start = a.source, time.time()
    if not (url.startswith("https://") or os.path.exists(url)):
        with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "recoveries.json")) as f:
            url = next((e["update"] for e in json.load(f)["recoveries"] if a.source in (e["version"], e["build"]) and e.get("update")), None)
        if not url:
            sys.exit("no address known for %s: give the update's" % a.source)
    os.makedirs(a.dir, exist_ok=True)
    remote = Remote(url)
    z = zipfile.ZipFile(remote)
    images = [n for n in z.namelist() if re.search(r"image_patches/cryptex-system-%s$" % ("arm64e" if a.arch == "arm64e" else "x86_64"), n)]
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        took = from_image(z, remote, images[0], a.arch, a.dir, pool) if images else from_payloads(z, remote, a.arch, a.dir, pool)
    if "dyld_shared_cache_" + a.arch not in took:
        sys.exit("no library cache for %s in this update" % a.arch)
    fetched = time.time()
    parts = {n: {"size": os.path.getsize(os.path.join(a.dir, n))} for n in sorted(took)}
    if not a.no_check:
        with concurrent.futures.ProcessPoolExecutor(os.cpu_count()) as pool:
            for n, (whole, directory) in zip(parts, pool.map(checked, [os.path.join(a.dir, n) for n in parts])):
                parts[n].update(sha256=whole, cdhash=directory)
    for n in parts:
        with open(os.path.join(a.dir, n), "rb") as f:
            parts[n]["uuid"] = f.read(HEAD)[0x58:0x68].hex()
    word = "not checked" if a.no_check else vouched(z, parts, a.arch != "arm64e")
    with open(os.path.join(a.dir, "cache.json"), "w") as f:
        json.dump({"signature": word, "update": url if url.startswith("https://") else os.path.basename(url), "arch": a.arch, "parts": parts}, f, indent=1)
    print("%d files, %.2f GB, from %.2f GB of an update of %.2f GB, in %.0f s%s" % (len(parts), sum(p["size"] for p in parts.values()) / 1e9, remote.got / 1e9, remote.size / 1e9, fetched - start,
          "" if a.no_check else "; checked in %.0f s: %s" % (time.time() - fetched, word)))


if __name__ == "__main__":
    main()
