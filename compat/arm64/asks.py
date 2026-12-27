#!/usr/bin/env python3
"""asks.py IMAGES NAME,... VERSION...: what small functions of a version's kernel decide by: whom they call, which bits and values they compare with, what they can return. No code."""
import bisect, json, plistlib, struct, sys, tempfile
from checks import Code
from facts import unwrap
from image import Image


def mask(x):
    n, r, s = x >> 22 & 1, x >> 16 & 63, x >> 10 & 63
    size = 64 if n else 32
    if not n:
        while size > 2 and s & (size >> 1) and size >> 1 > 1:
            if (~s & 63) >> (size.bit_length() - 1):
                break
            size >>= 1
        size = 32
    ones = (1 << (s & (size - 1)) + 1) - 1
    r &= size - 1
    return (ones >> r | ones << (size - r)) & ((1 << (64 if x >> 31 else 32)) - 1)


def facts(c, f):
    i = bisect.bisect_right(c.ends, f)
    end = c.ends[i] if i < len(c.ends) else f + 0x400
    calls = {at: t for at, t in c.calls.get(f, [])}
    out, at = [], f
    while at < min(end, f + 0x1000):
        x, = struct.unpack_from("<I", c.k, c.offset(at))
        if at in calls:
            out.append(c.name(calls[at]))
        elif x & 0x7F80001F == 0x7100001F:
            out.append("=%#x?" % (x >> 10 & 0xFFF))
        elif x & 0x7F80001F == 0x7200001F or x & 0x7F800000 == 0x12000000:
            out.append("&%#x" % mask(x))
        elif x & 0x7E000000 == 0x36000000:
            out.append("bit%d%s" % ((x >> 26 & 32) | (x >> 19 & 31), "?" if x >> 24 & 1 else "!"))
        elif x & 0x7F000000 in (0x34000000, 0x35000000):
            out.append("0?")
        elif x & 0xFFE0001F == 0x52800000:
            out.append("(%d)" % (x >> 5 & 0xFFFF))
        elif x in (0xD65F0FFF, 0xD65F0BFF, 0xD65F03C0):
            out.append("RETURN")
        elif x & 0x7F20001F in (0x6B00001F, 0x6B20001F):
            out.append("a=b?")
        elif x & 0x7F800000 == 0x53000000 and x >> 10 & 63 == x >> 16 & 63:
            out.append("bit%d" % (x >> 16 & 63))
        elif x & 0x7FE0FC00 in (0x1A800400, 0x1A800000):
            out.append("choose")
        elif x & 0x9F000000 == 0x90000000:
            imm = (x >> 5 & 0x7FFFF) << 2 | x >> 29 & 3
            y, = struct.unpack_from("<I", c.k, c.offset(at + 4))
            if y & 0xFFC00000 == 0x91000000:
                v = (at & ~0xFFF) + ((imm - (1 << 21) if imm >> 20 else imm) << 12) + (y >> 10 & 0xFFF)
                o = c.offset(v)
                t = c.k[o:o + 80].split(b"\0")[0] if o else b""
                if len(t) > 2 and all(32 <= z < 127 for z in t):
                    out.append(repr(t.decode()))
        elif x & 0xFFC00000 in (0x39000000, 0xB9000000) and x & 31 == 31:
            out.append("store 0")
        at += 4
    return out


def main():
    images, names = json.load(open(sys.argv[1])), sys.argv[2].split(",")
    for version in sys.argv[3:]:
        im = Image(next(e["url"] for e in images if e["version"] == version))
        man = next(i["Manifest"] for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap")
        with tempfile.TemporaryDirectory() as d:
            c = Code(unwrap(im.file(man["KernelCache"]["Info"]["Path"]), d, "k").read_bytes())
        c.ends = sorted(set(c.calls) | set(c.starts))
        print("=====", version, flush=True)
        for f in sorted(set(c.calls) | set(c.starts)):
            if c.name(f) in names and f in c.ends:
                print("##", c.name(f), "<-", " ".join(sorted(c.name(x) for x in c.by.get(f, ())))[:200], "\n  ", " ".join(facts(c, f))[:3000])


if __name__ == "__main__":
    main()
