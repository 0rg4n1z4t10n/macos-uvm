#!/usr/bin/env python3
"""kernel_facts.py KERNEL [REPORT...]: what an Apple silicon kernel collection holds that the kernel works through at each start. Prints names, sizes and counts only.
A REPORT of the boot test has lines like "time 12.7% at kernel+0x93c000", whose places get names here."""
import collections
import plistlib
import re
import struct
import sys
import time

SEGMENT, SYMTAB, FIXUPS, ENTRY = 0x19, 2, 0x80000034, 0x80000035


def commands(k, at):
    count, = struct.unpack_from("<I", k, at + 16)
    p = at + 32
    for _ in range(count):
        kind, size = struct.unpack_from("<II", k, p)
        yield kind, p, size
        p += size


def segments(k, at):
    for kind, p, _ in commands(k, at):
        if kind == SEGMENT:
            yield k[p + 8:p + 24].rstrip(b"\0").decode(), *struct.unpack_from("<QQQQ", k, p + 24), p


def entries(k):
    for kind, p, _ in commands(k, 0):
        if kind == ENTRY:
            va, at, name = struct.unpack_from("<QQI", k, p + 8)
            yield k[p + name:k.index(b"\0", p + name)].decode(), va, at


def symbols(k, at):
    for kind, p, _ in commands(k, at):
        if kind != SYMTAB:
            continue
        where, count, names, size = struct.unpack_from("<IIII", k, p + 8)
        for i in range(count):
            name, what, _, _, va = struct.unpack_from("<IBBHQ", k, where + 16 * i)
            if what & 0x0E == 0x0E and not what & 0xE0:
                yield va, k[names + name:k.index(b"\0", names + name)].decode()


def fixups(k):
    """Pointers that are fixed up at the start, by segment: (all, signed, 16 KB pages that hold one)."""
    out = {}
    segs = list(segments(k, 0))
    for kind, p, _ in commands(k, 0):
        if kind != FIXUPS:
            continue
        at, = struct.unpack_from("<I", k, p + 8)
        starts = at + struct.unpack_from("<I", k, at + 4)[0]
        for i in range(struct.unpack_from("<I", k, starts)[0]):
            off, = struct.unpack_from("<I", k, starts + 4 + 4 * i)
            if not off:
                continue
            page_size, form, base, _, pages = struct.unpack_from("<HHQIH", k, starts + off + 4)
            total = signed = used = 0
            for n in range(pages):
                first, = struct.unpack_from("<H", k, starts + off + 22 + 2 * n)
                if first == 0xFFFF:
                    continue
                used += 1
                q = segs[i][3] + n * page_size + first
                while True:
                    v, = struct.unpack_from("<Q", k, q)
                    total += 1
                    signed += v >> 63
                    step = v >> 51 & 0xFFF
                    if not step:
                        break
                    q += 4 * step
            out[segs[i][0]] = (form, total, signed, used * page_size)
    return out


def main():
    k = open(sys.argv[1], "rb").read()
    print("kernel collection", len(k), "bytes")
    for name, va, vs, at, fs, _ in segments(k, 0):
        print("  segment %-18s %10d in memory %10d in the file" % (name, vs, fs))
    for name, got in fixups(k).items():
        print("  pointers in %-18s form %d, %d, of them signed %d, on %d KB of pages" % (name, got[0], got[1], got[2], got[3] >> 10))
    every = list(entries(k))
    print(len(every), "entries")
    info = [s for s in segments(k, 0) if s[0] == "__PRELINK_INFO"][0]
    text = k[info[3]:info[3] + info[4]].rstrip(b"\0")
    began = time.time()
    try:
        whole = plistlib.loads(re.sub(rb' ID="\d+"', b"", text) if b"IDREF" not in text else text)
        print("driver descriptions: %d bytes, read here in %.0f ms" % (len(text), (time.time() - began) * 1e3))
    except Exception as why:
        whole = None
        print("driver descriptions: %d bytes, not a plain list (%s)" % (len(text), type(why).__name__))
    print("  begin with", re.sub(rb"[^ -~]", b".", text[:60]).decode(), "tags", len(re.findall(rb"<[a-z]+", text)), "references", text.count(b"IDREF"))
    sizes = {}
    for m in re.finditer(rb"<key>CFBundleIdentifier</key><string[^>]*>([^<]+)</string>", text):
        sizes[m[1].decode()] = m.start()
    print("  names of bundles in them:", len(sizes))
    print("  personalities:", text.count(b"<key>IOProviderClass</key>"), "keys", text.count(b"<key>"), "strings", text.count(b"<string"), "integers", text.count(b"<integer"),
          "dictionaries", text.count(b"<dict"))
    keys = collections.Counter(re.findall(rb"<key>([^<]+)</key>", text))
    print("  commonest keys:", ", ".join("%s %d" % (n.decode(), c) for n, c in keys.most_common(30)))
    kernel = [e for e in every if e[0] == "com.apple.kernel"][0]
    lo = [s for s in segments(k, kernel[2]) if s[0] == "__TEXT_EXEC"][0][1]
    names = sorted(symbols(k, kernel[2]))
    print("kernel: %d names of places" % len(names))
    pages = collections.Counter()
    runs = 0
    for path in sys.argv[2:]:
        for block in re.split(r"(?m)^set ", open(path, errors="replace").read()):
            got = re.findall(r"(?m)^time +([\d.]+)% at kernel\+(0x[0-9a-f]+)", block)
            if len(got) < 10 or "every 500 us" not in block:
                continue
            runs += 1
            for share, page in got:
                pages[int(page, 16)] += float(share)
    print("profile of %d starts, mean share of a page and the names in it" % runs)
    for page, share in pages.most_common(60):
        inside = [n for va, n in names if lo + page <= va < lo + page + 0x1000]
        before = [n for va, n in names if va < lo + page][-1:]
        print("  %5.2f%% %#x %s" % (share / runs, page, ", ".join((before + inside)[:14])))


if __name__ == "__main__":
    main()
