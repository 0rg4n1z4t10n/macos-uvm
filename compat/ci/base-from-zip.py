#!/usr/bin/env python3
"""base-from-zip.py ZIP [OUT]: the recovery system for Intel in a whole macOS update (com_apple_MobileAsset_MacSoftwareUpdate/*.zip),
which Apple serves by itself and which an installer carries. ZIP may be an address: then only the parts needed are read.
Without OUT it only says which file that is.

In 11 it is AssetData/Restore/BaseSystem.dmg. From 12.0.1 on it is there as basesystem_patches/x86_64BaseSystem.dmg: a "BXDIFF50" patch to
nothing, which is 60 bytes (magic, 8 unknown, size of the result, size of the control part, here 0, size of the rest, SHA-1 of the
result) and then the whole result in pbzx: "pbzx", 8 bytes, and for each piece its size, its packed size, both big-endian, and an xz stream.
Either way the result has to match the chunk list beside it, AssetData/Restore/BaseSystem.chunklist."""
import collections, concurrent.futures, hashlib, io, lzma, os, struct, sys, time, urllib.request, zipfile


# Apple's key for chunk lists, as in vmm/ci/chunklist.py.
APPLE_KEY = 0xC3E748CAD9CD384329E10E25A91E43E1A762FF529ADE578C935BDDF9B13F2179D4855E6FC89E9E29CA12517D17DFA1EDCE0BEBF0EA7B461FFE61D94E2BDF72C196F89ACD3536B644064014DAE25A15DB6BB0852ECBD120916318D1CCDEA3C84C92ED743FC176D0BACA920D3FCF3158AFF731F88CE0623182A8ED67E650515F75745909F07D415F55FC15A35654D118C55A462D37A3ACDA08612F3F3F6571761EFCCBCC299AEE99B3A4FD6212CCFFF5EF37A2C334E871191F7E1C31960E010A54E86FA3F62E6D6905E1CD57732410A3EB0C6B4DEFDABE9F59BF1618758C751CD56CEF851D1C0EAA1C558E37AC108DA9089863D20E2E7E4BF475EC66FE6B3EFDCF


class Remote(io.RawIOBase):
    """A file on a web server that can be read from anywhere in it."""

    def __init__(self, url):
        self.url, self.at, self.r = url, 0, None
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as r:
            self.size = int(r.headers["Content-Length"])

    def readable(self):
        return True

    def seekable(self):
        return True

    def tell(self):
        return self.at

    def seek(self, to, whence=0):
        to += (0, self.at, self.size)[whence]
        if to != self.at and self.r:
            self.r.close()
            self.r = None
        self.at = to
        return to

    def readinto(self, b):
        if self.at >= self.size:
            return 0
        for tries in range(8):
            try:
                if not self.r:
                    self.r = urllib.request.urlopen(urllib.request.Request(self.url, headers={"Range": "bytes=%d-" % self.at}), timeout=60)
                    if self.r.status != 206:
                        sys.exit("the server sends no parts of files")
                got = self.r.read(len(b))
                if got:
                    b[:len(got)] = got
                    self.at += len(got)
                    return len(got)
            except OSError as e:
                if getattr(e, "code", 500) < 500:
                    raise
            self.r = None
            time.sleep(2 * tries)
        raise OSError("%s: no answer at byte %d" % (self.url, self.at))


z = zipfile.ZipFile(io.BufferedReader(Remote(sys.argv[1]), 1 << 20) if sys.argv[1].startswith("http") else sys.argv[1])
names = {i.filename: i.file_size for i in z.infolist()}
plain, patch, chunks = "AssetData/Restore/BaseSystem.dmg", "AssetData/payloadv2/basesystem_patches/x86_64BaseSystem.dmg", "AssetData/Restore/BaseSystem.chunklist"
name = next((n for n in (plain, patch) if n in names), None)
if not name:
    print("\n".join("%14d %s" % (s, n) for n, s in names.items() if ".dmg" in n or n.endswith(".chunklist")))
    sys.exit("no recovery system in this zip")
print("recovery system: %s, %d bytes; %s" % (name, names[name], ", ".join("%s %s at %d, %d bytes" % (n.rsplit("/", 1)[1], {0: "stored", 8: "deflated"}.get(z.getinfo(n).compress_type), z.getinfo(n).header_offset, z.getinfo(n).compress_size) for n in (name, chunks))))
if len(sys.argv) < 3:
    sys.exit()


def need(f, n):
    b = f.read(n)
    if len(b) != n:
        sys.exit("%s ends too early" % name)
    return b


def whole(f):
    while True:
        b = f.read(4 << 20)
        if not b:
            return
        yield b


def patched(f):
    magic, _, size, control, rest, sha1 = struct.unpack("<8s4Q20s", need(f, 60))
    if magic != b"BXDIFF50" or control or rest != names[name] - 60 or need(f, 4) != b"pbzx":
        sys.exit("a patch of another kind: %r, control %d" % (magic, control))
    need(f, 8)
    seen, count, left = hashlib.sha1(), 0, rest - 12

    def unpack(b, n):
        b = lzma.decompress(b) if b[:6] == b"\xfd7zXZ\0" else b
        if len(b) != n:
            sys.exit("a piece has another size")
        return b
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        waiting = collections.deque()
        while left or waiting:
            while left and len(waiting) < 32:
                n, packed = struct.unpack(">2Q", need(f, 16))
                waiting.append(pool.submit(unpack, need(f, packed), n))
                left -= 16 + packed
            b = waiting.popleft().result()
            seen.update(b)
            count += len(b)
            yield b
    if count != size or seen.digest() != sha1:
        sys.exit("the recovery system has another size or checksum than the patch says")


with z.open(name) as f, open(sys.argv[2], "wb") as out:
    for b in (whole if name == plain else patched)(f):
        out.write(b)
c = z.read(chunks)
count, at, end = struct.unpack_from("<3Q", c, 12)
padded = int("1" + "f" * 404 + "003031300d060960864801650304020105000420" + "0" * 64, 16) | int.from_bytes(hashlib.sha256(c[:end]).digest(), "big")
if c[10] != 1 or end != at + 36 * count or len(c) != end + 256 or pow(int.from_bytes(c[end:], "little"), 0x10001, APPLE_KEY) != padded:
    sys.exit("the chunk list isn't signed by Apple")
with open(sys.argv[2], "rb") as f:
    for i in range(count):
        size, digest = struct.unpack_from("<I32s", c, at + 36 * i)
        if hashlib.sha256(f.read(size)).digest() != digest:
            sys.exit("the recovery system doesn't match its chunk list")
    if f.read(1):
        sys.exit("the recovery system is longer than its chunk list")
print("written, Apple's signature on the chunk list good, %d chunks match" % count)
