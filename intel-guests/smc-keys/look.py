#!/usr/bin/env python3
"""look.py URL CHIP...: what Apple's restore image for Apple silicon says about the SMC's keys on each CHIP (0x6050 is the M5 Max): in the SMC's own program and in the kernel's drivers.
Reads those parts from Apple's server, runs and keeps nothing. Prints names, places and numbers, never code, and never the bytes beside a key's name."""
import plistlib, re, struct, subprocess, sys, tempfile, zlib, pathlib, urllib.request

NAMES = {b"OSK0": "OSK0", b"OSK1": "OSK1", b"#KEY": "#KEY", b"TB0T": "TB0T", b"ACLW": "ACLW"}


class Image:
    def __init__(self, url):
        self.url, self.files = url, {}
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as r:
            total = int(r.headers["Content-Length"])
        t = self.read(total - 70000, 70000)
        size, at = struct.unpack_from("<2I", t, t.rfind(b"PK\5\6") + 12)
        if (j := t.rfind(b"PK\6\6")) >= 0:
            size, at = struct.unpack_from("<2Q", t, j + 40)
        d, p = self.read(at, size), 0
        while d[p:p + 4] == b"PK\1\2":
            method, = struct.unpack_from("<H", d, p + 10)
            packed, whole, n, x, c = struct.unpack_from("<2I3H", d, p + 20)
            off, = struct.unpack_from("<I", d, p + 42)
            name, extra, q = d[p + 46:p + 46 + n].decode(), d[p + 46 + n:p + 46 + n + x], 0
            while q + 4 <= len(extra):
                k, l = struct.unpack_from("<2H", extra, q)
                if k == 1:
                    v = iter(struct.unpack_from("<%dQ" % (l // 8), extra, q + 4))
                    whole, packed, off = (next(v) if y == 0xFFFFFFFF else y for y in (whole, packed, off))
                q += 4 + l
            self.files[name] = method, packed, off
            p += 46 + n + x + c

    def read(self, a, n):
        for i in range(4):
            try:
                with urllib.request.urlopen(urllib.request.Request(self.url, headers={"Range": "bytes=%d-%d" % (a, a + n - 1)}), timeout=120) as r:
                    return r.read()
            except OSError as e:
                err = e
        raise err

    def file(self, name):
        method, packed, off = self.files[name]
        a, b = struct.unpack("<2H", self.read(off + 26, 4))
        d = self.read(off + 30 + a + b, packed)
        return zlib.decompress(d, -15) if method == 8 else d


def der(b, p):
    n, p = b[p + 1], p + 2
    if n & 0x80:
        c = n & 0x7F
        n, p = int.from_bytes(b[p:p + c], "big"), p + c
    return b[p:p + n], p + n


def unwrap(b):
    """An IM4P's content, unpacked, and whether a key bag says that it's encrypted."""
    b, _ = der(b, 0)
    p = 0
    for _ in range(3):
        _, p = der(b, p)
    d, p = der(b, p)
    locked = p < len(b) and b[p] == 4
    if d[:3] == b"bvx":
        with tempfile.TemporaryDirectory() as t:
            pathlib.Path(t, "in").write_bytes(d)
            subprocess.run(["lzfse", "-decode", "-i", t + "/in", "-o", t + "/out"], check=True)
            d = pathlib.Path(t, "out").read_bytes()
    return d, locked


class Part:
    """One Mach-O in a kernel collection."""
    def __init__(self, k, name, at):
        self.name, self.sections, self.k, self.at = name, [], k, at
        n, p = struct.unpack_from("<I", k, at + 16)[0], at + 32
        for _ in range(n):
            c, s = struct.unpack_from("<2I", k, p)
            if c == 0x19:
                for i in range(struct.unpack_from("<I", k, p + 64)[0]):
                    q = p + 72 + 80 * i
                    a, z, off = struct.unpack_from("<2QI", k, q + 32)
                    self.sections.append((k[q + 16:q + 32].split(b"\0")[0].decode() + "," + k[q:q + 16].split(b"\0")[0].decode(), a, z, off))
            p += s

    def text(self):
        return [s for s in self.sections if s[0].endswith("__text")]

    def strings(self):
        for n, a, z, off in self.sections:
            if n.endswith("__cstring") or n.endswith("__os_log") or n.endswith("__const"):
                for m in re.finditer(rb"[\x20-\x7e]{4,}(?=\0)", self.k[off:off + z]):
                    yield a + m.start(), m[0].decode()


def collection(k):
    n, p = struct.unpack_from("<I", k, 16)[0], 32
    for _ in range(n):
        c, s = struct.unpack_from("<2I", k, p)
        if c == 0x80000035:
            _, at, o = struct.unpack_from("<2QI", k, p + 8)
            yield Part(k, k[p + o:p + s].split(b"\0")[0].decode(), at)
        p += s


def constants(k, part):
    """Where a key's name is put into a register: movz and movk with its two halves, in either order of bytes."""
    want = {}
    for n in (b"OSK0", b"OSK1", b"#KEY"):
        for v, how in ((int.from_bytes(n, "big"), ""), (int.from_bytes(n, "little"), " (bytes the other way)")):
            want[v] = n.decode() + how
    for _, a, z, off in part.text():
        words = struct.unpack_from("<%dI" % (z // 4), k, off)
        for i, w in enumerate(words):
            if w & 0x7F800000 != 0x52800000 or w >> 21 & 3:
                continue
            low, d = w >> 5 & 0xFFFF, w & 31
            for j in range(i + 1, min(i + 6, len(words))):
                x = words[j]
                if x & 0x7F800000 == 0x72800000 and x >> 21 & 3 == 1 and x & 31 == d and (v := (x >> 5 & 0xFFFF) << 16 | low) in want:
                    yield want[v], a + 4 * i


def symbols(k):
    """The kernel's own names for its functions."""
    out = {}
    for p in collection(k):
        n, c = struct.unpack_from("<I", k, p.at + 16)[0], p.at + 32
        for _ in range(n):
            t, z = struct.unpack_from("<2I", k, c)
            if t == 2:
                so, sn, to, _ = struct.unpack_from("<4I", k, c + 8)
                for i in range(sn):
                    x, kind, _, _, v = struct.unpack_from("<IBBHQ", k, so + 16 * i)
                    if v and not kind & 0xE0 and kind & 0xE == 0xE:
                        out.setdefault(v, k[to + x:k.index(b"\0", to + x)].decode())
            c += z
    return out


def outline(k, part, names, wanted, numbers, span=(0, 0)):
    """What the functions of PART do that use one of the WANTED texts or NUMBERS: which texts, numbers and calls, in order. Not their code."""
    texts = {a: s for a, s in part.strings()}
    data = [(a, a + z, off - a) for n, a, z, off in part.sections if "const" in n or "data" in n]
    funcs, calls = [], {}
    for _, a, z, off in part.text():
        words = struct.unpack_from("<%dI" % (z // 4), k, off)
        starts = [i for i, w in enumerate(words) if w == 0xD503237F] + [len(words)]
        for b, e in zip(starts, starts[1:]):
            page, seen = {}, []
            for i in range(b, e):
                w, pc = words[i], a + 4 * i
                if w & 0x9F000000 == 0x90000000:
                    imm = (w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3
                    page[w & 31] = (pc & ~0xFFF) + ((imm - (1 << 21) if imm >> 20 else imm) << 12)
                elif w & 0xFFC00000 == 0x91000000 and w >> 5 & 31 in page:
                    t = page[w >> 5 & 31] + (w >> 10 & 0xFFF)
                    if t in texts:
                        seen.append((pc, "text", texts[t]))
                    elif table := next((o for x, y, o in data if x <= t < y), None):
                        raw = k[t + table:t + table + 1024]
                        said = [raw[i:i + 4][::-1].decode() if re.fullmatch(rb"[A-Za-z0-9#$ *_-]{4}", raw[i:i + 4]) else "." for i in range(0, 1024, 4)]
                        seen.append((pc, "table at %#x" % t, " ".join(said).strip(". ") if sum(x != "." for x in said) > 3 else ""))
                elif w & 0xFC000000 == 0x94000000:
                    imm = w & 0x3FFFFFF
                    t = pc + 4 * (imm - (1 << 26) if imm >> 25 else imm)
                    seen.append((pc, "call", t))
                    calls.setdefault(t, set()).add(a + 4 * b)
                elif w & 0x7F800000 == 0x52800000 and not w >> 21 & 3 and ((w >> 5 & 0xFFFF) in numbers or span[0] <= a + 4 * b < span[1]):
                    seen.append((pc, "number", hex(w >> 5 & 0xFFFF)))
                elif w & 0x7F800000 == 0x72800000 and span[0] <= a + 4 * b < span[1]:
                    seen.append((pc, "and its upper half", hex(w >> 5 & 0xFFFF)))
                elif w & 0x7E000000 == 0x36000000 and span[0] <= a + 4 * b < span[1]:
                    seen.append((pc, "asks for bit", (w >> 26 & 32) | (w >> 19 & 31)))
                elif w == 0xD65F0FFF and span[0] <= a + 4 * b < span[1]:
                    seen.append((pc, "returns", ""))
                elif w & 0xFFFFFC00 in (0xD73F0800, 0xD73F0C00, 0xD71F0800) and span[0] <= a + 4 * b < span[1]:
                    seen.append((pc, "calls a method", ""))
                elif w & 0x7F80001F == 0x7100001F and ((w >> 10 & 0xFFF) in numbers or span[0] <= a + 4 * b < span[1]) and not w >> 22 & 1:
                    seen.append((pc, "compares with", hex(w >> 10 & 0xFFF)))
            funcs.append((a + 4 * b, a + 4 * e, seen))
    for b, e, seen in funcs:
        if span[0] <= b < span[1] or not span[1] and any(kind == "text" and x in wanted or kind in ("number", "compares with") for _, kind, x in seen):
            print("  function %#x, %d bytes, called directly from %s" % (b, e - b, ", ".join("%#x" % c for c in sorted(calls.get(b, []))) or "nowhere"))
            joined = []
            for n, (pc, kind, x) in enumerate(seen):
                if kind == "and its upper half":
                    before = next((i for i in range(len(joined) - 1, -1, -1) if joined[i][1] == "number"), None)
                    if before is None or pc - joined[before][0] > 8:
                        continue
                    v = int(x, 16) << 16 | int(joined[before][2], 16)
                    name = v.to_bytes(4, "big")
                    joined[before] = (joined[before][0], "number", hex(v) + (" = " + repr(name.decode()) if all(32 <= c < 127 for c in name) else ""))
                elif not (kind == "call" and names.get(x) in ("_printf", "_ml_get_interrupts_enabled", "_IOLog", "_kprintf")):
                    joined.append((pc, kind, x))
            for pc, kind, x in joined:
                if kind == "call":
                    x = names.get(x, "%#x" % x) if x not in [f[0] for f in funcs] else "%#x here" % x
                print("    +%#x %s %s" % (pc - b, kind, str(x)[:900]))


def look(im, chip, identity):
    man = identity["Manifest"]
    print("\n## chip 0x%x, %s, %s" % (chip, identity["Info"]["DeviceClass"], identity.get("Ap,ProductType", "")))
    for part in sorted(k for k in man if "smc" in k.lower() and "Path" in man[k].get("Info", {})):
        path = man[part]["Info"]["Path"]
        d, locked = unwrap(im.file(path))
        zeros = d.count(0) * 100 // max(len(d), 1)
        print("%s: %s, %d bytes, %s, %d %% of them zero" % (part, path, len(d), "encrypted" if locked else "not encrypted", zeros))
        for n, said in NAMES.items():
            print("  %s: %d times, %d with its bytes the other way" % (said, d.count(n), d.count(n[::-1])))
    path = man["KernelCache"]["Info"]["Path"]
    k, locked = unwrap(im.file(path))
    parts = list(collection(k))
    print("kernel: %s, %d bytes, %d parts; OSK0 as text %d times, OSK1 %d" % (path, len(k), len(parts), k.count(b"OSK0") + k.count(b"0KSO"), k.count(b"OSK1") + k.count(b"1KSO")))
    print("parts with SMC or Steal in their name:", ", ".join(p.name for p in parts if re.search("smc|steal", p.name, re.I)))
    for p in parts:
        for name, a in constants(k, p):
            if name[:3] == "OSK" or "SMC" in p.name:
                print("  %s is made in %s at %#x" % (name, p.name, a))
        smc = "SMC" in p.name
        for a, s in p.strings():
            if "OSK" in s and smc or "DSMOS" in s or (smc and re.search(r"entitle|com\.apple\.|privil|root|allow|deny|denied|filter|restrict|blocked|hidden|protect", s, re.I) and len(s) < 160):
                print("  text in %s: %s" % (p.name, s))
    if chip == 0x6050:
        names = symbols(k)
        print("names of functions known: %d" % len(names))
        smc = next(p for p in parts if p.name == "com.apple.driver.AppleSMC")
        for span in ((0x9684000, 0x96844DC), (0x9690400, 0x9691D80), (0x9691F00, 0x9692100), (0x96A2208, 0x96A2C00)):
            outline(k, smc, names, [], [], tuple(0xFFFFFE0000000000 + x for x in span))
        print("SMC in the image's file names: " + (", ".join(n for n in im.files if "smc" in n.lower()) or "none"))


if __name__ == "__main__":
    im = Image(sys.argv[1])
    ids = plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]
    for chip in (int(c, 16) for c in sys.argv[2:]):
        mine = [i for i in ids if int(i.get("ApChipID", "0"), 16) == chip and i["Info"].get("RestoreBehavior", "Erase") == "Erase" and "KernelCache" in i["Manifest"]]
        if mine:
            look(im, chip, mine[0])
        else:
            print("\n## chip 0x%x: not in this image" % chip)
    print("\nall chips:", sorted({i.get("ApChipID") for i in ids}))
