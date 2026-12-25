#!/usr/bin/env python3
"""symbolize.py COLLECTION ADDRESS...: driver and function of each address (hexadecimal, not slid)."""
import struct, sys

b = open(sys.argv[1], "rb").read()


def commands(at):
    n = struct.unpack_from("<I", b, at + 16)[0]
    p = at + 32
    for _ in range(n):
        cmd, size = struct.unpack_from("<2I", b, p)
        yield cmd, p
        p += size


entries = []
for cmd, p in commands(0):
    if cmd & 0x7FFFFFFF == 0x35:
        vm, off, name = struct.unpack_from("<2QI", b, p + 8)
        entries.append((b[p + name:b.index(b"\0", p + name)].decode(), off))


def functions(driver, pattern):
    """Which functions each function of a driver calls, by name. Its code itself stays out of our logs: it is Apple's."""
    import re, subprocess, tempfile
    names, mine = {}, []
    for name, off in entries:
        segs, tab = [], None
        for cmd, p in commands(off):
            if cmd == 0x19:
                segs.append((b[p + 8:p + 24].rstrip(b"\0"),) + struct.unpack_from("<3Q", b, p + 24))
            if cmd == 2:
                tab = struct.unpack_from("<4I", b, p + 8)
        for i in range(tab[1] if tab else 0):
            sx, ty, _, _, v = struct.unpack_from("<IBBHQ", b, tab[0] + 16 * i)
            if v and not ty & 0xE0 and ty & 0x0E == 0x0E:
                names[v] = b[tab[2] + sx:b.index(b"\0", tab[2] + sx)].decode("utf-8", "replace")
                if name == driver:
                    mine.append((v, segs))
    mine.sort()
    for n, (v, segs) in enumerate(mine):
        if not re.search(pattern, names[v]):
            continue
        for seg, va, vs, fo in segs:
            if va <= v < va + vs and seg in (b"__TEXT", b"__TEXT_EXEC"):
                end = min([m for m, _ in mine if m > v] + [v + 4096, va + vs])
                with tempfile.NamedTemporaryFile() as t:
                    t.write(b[fo + v - va:fo + end - va])
                    t.flush()
                    out = subprocess.run(["objdump", "-D", "-b", "binary", "-m", "i386:x86-64", "--no-show-raw-insn", "--adjust-vma=%#x" % v, t.name], capture_output=True, text=True).stdout
                calls = [names.get(int(x, 16), "?") for x in re.findall(r"(?:call|jmp)\s+0x([0-9a-f]+)", out) if not v <= int(x, 16) < end]
                print("FUNCTION %s (%d bytes): %s" % (names[v], end - v, " ".join(calls)))


if sys.argv[2:3] == ["functions"]:
    functions(*sys.argv[3:5])
    sys.exit()
for text in sys.argv[2:]:
    want, best = int(text, 16), None
    for name, off in entries:
        for cmd, p in commands(off):
            if cmd == 0x19:
                va, vs, fo = struct.unpack_from("<3Q", b, p + 24)
                if va <= want < va + vs:
                    best = name, off, b[p + 8:p + 24].rstrip(b"\0").decode(), va, fo
    if not best:
        print("%x: in none of %d parts" % (want, len(entries)))
        continue
    name, off, seg, va, fo = best
    symbols = []
    for cmd, p in commands(off):
        if cmd == 2:
            so, n, st, _ = struct.unpack_from("<4I", b, p + 8)
            for i in range(n):
                sx, ty, _, _, v = struct.unpack_from("<IBBHQ", b, so + 16 * i)
                if v and v <= want and not ty & 0xE0:
                    symbols.append((v, b[st + sx:b.index(b"\0", st + sx)].decode("utf-8", "replace")))
    symbols.sort()
    print("%x: %s %s+0x%x" % (want, name, seg, want - va), *(["%s+0x%x" % (s, want - v) for v, s in symbols[-1:]] or ["no symbols"]))
