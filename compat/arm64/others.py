#!/usr/bin/env python3
"""others.py IMAGES WORK OUT: which functions of macOS 12.0.1's kernel for a virtual Mac do two public projects change (binary differences under their patches/), next to the places that our loader changes?
Keeps names, places and the kind of change only: no byte of a patch or of Apple's kernel is printed or written to OUT."""
import bisect, bz2, json, pathlib, re, struct, subprocess, sys, tempfile
from facts import unwrap
from image import Image
import plistlib

REPOS = ["https://github.com/nick-botticelli/vma2pwn", "https://github.com/NyanSatan/Virtual-iBoot-Fun"]
OURS = json.loads(sys.argv[4]) if __name__ == "__main__" and len(sys.argv) > 4 else {}


def number(b, p):
    v, = struct.unpack_from("<Q", b, p)
    return -(v & (1 << 63) - 1) if v >> 63 else v


def apply(patch, old):
    new, at, src = bytearray(), 0, 0
    if patch[:8] == b"BSDIFF40":
        c, d, size = (number(patch, x) for x in (8, 16, 24))
        control, diff, extra = bz2.decompress(patch[32:32 + c]), bz2.decompress(patch[32 + c:32 + c + d]), bz2.decompress(patch[32 + c + d:])
        streams = None
    elif patch[:16] == b"ENDSLEY/BSDIFF43":
        size, streams = number(patch, 16), bz2.decompress(patch[24:])
    else:
        return None
    p = dp = ep = 0
    while len(new) < size:
        x, y, z = (number(streams if streams is not None else control, p + 8 * i) for i in range(3))
        p += 24
        if streams is not None:
            d, e = streams[p:p + x], streams[p + x:p + x + y]
            p += x + y
        else:
            d, e = diff[dp:dp + x], extra[ep:ep + y]
            dp, ep = dp + x, ep + y
        piece = old[src:src + x]
        if d.count(0) == len(d):
            new += piece
        else:
            q = bytearray(piece)
            for m in re.finditer(rb"[^\0]", d):
                q[m.start()] = (q[m.start()] + d[m.start()]) & 255
            new += q
        new += e
        src += x + z
    return bytes(new)


class Kernel:
    def __init__(self, k):
        self.k, self.names, self.starts, self.segments, self.parts = k, [], [], [], []
        entries = [(k[p + struct.unpack_from("<I", k, p + 24)[0]:p + s].split(b"\0")[0].decode(), struct.unpack_from("<Q", k, p + 16)[0]) for c, p, s in self.load(0) if c == 0x80000035]
        found = {}
        for name, at in entries:
            for c, p, s in self.load(at):
                if c == 0x19:
                    va, size, off, fs = struct.unpack_from("<4Q", k, p + 24)
                    self.segments.append((off, off + fs, va, name, k[p + 8:p + 24].rstrip(b"\0").decode()))
                elif c == 2:
                    so, n, st, _ = struct.unpack_from("<4I", k, p + 8)
                    for i in range(n):
                        x, t, _, _, v = struct.unpack_from("<IBBHQ", k, so + 16 * i)
                        if t & 0xE == 0xE and not t & 0xE0 and v:
                            found[v] = k[st + x:k.index(b"\0", st + x)].decode("latin-1")
        self.starts = sorted(found)
        self.names = [found[v] for v in self.starts]
        self.base = min(struct.unpack_from("<Q", k, p + 24)[0] for c, p, s in self.load(0) if c == 0x19)

    def load(self, at):
        n, = struct.unpack_from("<I", self.k, at + 16)
        p = at + 32
        for _ in range(n):
            c, s = struct.unpack_from("<2I", self.k, p)
            yield c, p, s
            p += s

    def va(self, off):
        return next((va + off - a for a, b, va, _, _ in self.segments if a <= off < b), None)

    def where(self, off):
        for a, b, va, name, seg in self.segments:
            if a <= off < b:
                v = va + off - a
                i = bisect.bisect_right(self.starts, v) - 1
                sym = self.names[i] if i >= 0 and v - self.starts[i] < 0x4000 else "?"
                return "%s %s %s+%#x" % (name.split(".")[-1], seg, sym, v - self.starts[i] if sym != "?" else 0), v
        return "outside", None

    def offset(self, va):
        return next((a + va - s for a, b, s, _, _ in self.segments if s <= va < s + b - a), None)

    def texts(self, off):
        """The texts that the code from the function's start (or 1 KB before) to 1 KB after names."""
        out, page = [], {}
        lo = off - 0x400
        for o in range(off, max(off - 0x1000, 0), -4):
            if struct.unpack_from("<I", self.k, o)[0] in (0xD503237F, 0xD503233F):
                lo = o
                break
        for o in range(lo, off + 0x400, 4):
            w, = struct.unpack_from("<I", self.k, o)
            if o > off and w in (0xD503237F, 0xD503233F):
                break
            if w & 0x9F000000 == 0x90000000:
                imm = (w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3
                page[w & 31] = ((self.va(o) or 0) & ~0xFFF) + ((imm - (1 << 21) if imm >> 20 else imm) << 12)
            elif w & 0xFFC00000 == 0x91000000 and w >> 5 & 31 in page:
                t = self.offset(page[w >> 5 & 31] + (w >> 10 & 0xFFF))
                if t:
                    s = self.k[t:t + 90].split(b"\0")[0]
                    if 6 < len(s) and all(32 <= c < 127 or c == 10 for c in s):
                        out.append(s[:70].decode())
        return out[:5]


def kind(w):
    if w == 0xD503201F:
        return "nothing"
    if w in (0xD65F03C0, 0xD65F0FFF, 0xD65F0BFF):
        return "return"
    if w & 0x7F80001F in (0x52800000,) or w & 0x7FE0FFFF == 0x2A0003E0 and w >> 16 & 31 == 31:
        return "result = %d" % (w >> 5 & 0xFFFF if w & 0x7F800000 == 0x52800000 else 0)
    if w & 0xFC000000 == 0x14000000:
        return "jump"
    if w & 0xFC000000 == 0x94000000:
        return "another call"
    if w & 0xFF000010 == 0x54000000 or w & 0x7E000000 in (0x34000000, 0x36000000):
        return "another condition"
    return "other code"


def main():
    im = Image(next(e["url"] for e in json.load(open(sys.argv[1])) if e["build"] == "21A559"))
    man = next(i["Manifest"] for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap")
    with tempfile.TemporaryDirectory() as d:
        kernel = unwrap(im.file(man["KernelCache"]["Info"]["Path"]), d, "k").read_bytes()
    K = Kernel(kernel)
    print("kernel", len(kernel), "names", len(K.names))
    seen = []
    for url in REPOS:
        at = pathlib.Path(sys.argv[2], url.rsplit("/", 1)[1])
        subprocess.run(["git", "clone", "-q", "--depth", "1", url, str(at)], check=True)
        for f in sorted(p for p in at.rglob("*") if p.is_file() and "patches" in p.parts):
            b = f.read_bytes()
            size = number(b, 24) if b[:8] == b"BSDIFF40" else number(b, 16) if b[:16] == b"ENDSLEY/BSDIFF43" else None
            print("==", at.name, f.relative_to(at), len(b), "bytes, form", b[:16].decode("latin-1").split("\0")[0] if size else "?", "result", size)
            if "kernel" not in f.name.lower() or size != len(kernel):
                continue
            new = apply(b, kernel)
            changed = [o for o in range(0, len(kernel) & ~4095, 4096) if new[o:o + 4096] != kernel[o:o + 4096]]
            words = [o for p in changed for o in range(p, p + 4096, 4) if new[o:o + 4] != kernel[o:o + 4]]
            groups = []
            for o in words:
                if groups and o - groups[-1][-1] <= 64:
                    groups[-1].append(o)
                else:
                    groups.append([o])
            print(len(words), "words in", len(groups), "places")
            for g in groups:
                name, v = K.where(g[0])
                row = [at.name, name, len(g), sorted({kind(struct.unpack_from("<I", new, o)[0]) for o in g}) if "EXEC" in name or "TEXT" in name else ["data"], K.texts(g[0]) if "EXEC" in name else []]
                seen.append(row)
                print("  ", *row[1:], flush=True)
    print("== ours")
    for n, off in OURS.items():
        if isinstance(off, int) and off:
            o = K.offset(K.base + off)
            print("  ", n, K.where(o)[0] if o else "?", K.texts(o) if o else "")
    pathlib.Path(sys.argv[3], "others.json").write_text(json.dumps(seen, indent=1))


if __name__ == "__main__":
    main()
