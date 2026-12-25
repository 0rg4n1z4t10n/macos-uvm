"""Apple's whole macOS update as a source of files: a zip on Apple's server that is read in ranges. Its payloads (AssetData/payloadv2/payload.NNN) are
pbzx around Apple's archive format: "YAA1" or "AA01", the header's size, then fields of a three-letter key, a type and a value; the contents follow the header."""
import collections, io, json, lzma, os, re, struct, sys, time, urllib.request, zipfile

here = os.path.dirname(os.path.abspath(__file__))
_text = open(os.path.join(here, "base-from-zip.py")).read()
exec(compile(_text[_text.index("class Remote"):_text.index("\nz = zipfile")], "base-from-zip.py", "exec"))
FIXED = {"1": 1, "2": 2, "4": 4, "8": 8, "F": 4, "G": 20, "H": 32, "I": 48, "J": 64, "S": 8, "T": 12, "*": 0}


def entry(version):
    """The line of a version or build in recoveries.json."""
    with open(os.path.join(here, "..", "recoveries.json")) as f:
        return next(e for e in json.load(f)["recoveries"] if version in (e["version"], e["build"]) and e.get("update"))


def opened(url):
    return zipfile.ZipFile(io.BufferedReader(Remote(url), 1 << 20) if url.startswith("http") else url)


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


def entries(f):
    """(header, kind, path, size of the contents, stream) of each file, folder and link; what the caller doesn't read of the contents is skipped."""
    s = Stream(f)
    while True:
        head = s.read(6)
        if not head:
            return
        if head[:4] not in (b"YAA1", b"AA01"):
            raise ValueError("%r in place of an entry" % head)
        h, data = fields(s.read(struct.unpack("<H", head[4:])[0] - 6))
        s.left = data
        yield h, h.get("TYP", b"?").decode("latin-1"), h.get("PAT", b"").decode("utf-8", "surrogateescape"), s
        s.skip(s.left)
