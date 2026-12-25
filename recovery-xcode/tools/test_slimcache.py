#!/usr/bin/env python3
"""Tests slimcache.py on a small made-up cache of two parts, on Linux or macOS: test_slimcache.py [HOSTFS]
With HOSTFS (vmm/hostbase/build/hostfs) the result also goes through the `cache` line of a disk's spec."""
import hashlib, json, os, random, shutil, struct, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
PAGE, BASE, STEP, MASK = 4096, 0x7FF800000000, 0x10000000, 0x00FFFF0000000000
LOAD, WEAK, REEXPORT, UPWARD = 0xC, 0x80000018, 0x8000001F, 0x80000023
FW = "/System/Library/Frameworks/%s.framework/Versions/A/%s"
rnd = random.Random(7)


def up(n, to=PAGE):
    return -(-n // to) * to


def leb(n):
    out = b""
    while n > 127:
        out, n = out + bytes([n & 127 | 128]), n >> 7
    return out + bytes([n])


def make_trie(names):
    root = {}
    for name, value in names.items():
        node = root
        for c in name.encode():
            node = node.setdefault(c, {})
        node[None] = value
    nodes = []

    def pack(node):
        me = len(nodes)
        nodes.append(None)
        edges = []
        for c, child in node.items():
            if c is None:
                continue
            edge = bytes([c])
            while len(child) == 1 and None not in child:
                (c, child), = child.items()
                edge += bytes([c])
            edges.append((edge, pack(child)))
        nodes[me] = (leb(node[None]) if None in node else b"", edges)
        return me
    pack(root)
    offsets, data = [0] * len(nodes), b""
    while True:
        blobs = [leb(len(v)) + v + bytes([len(e)]) + b"".join(s + b"\0" + leb(offsets[n]) for s, n in e) for v, e in nodes]
        new = [sum(map(len, blobs[:i])) for i in range(len(blobs))]
        if new == offsets:
            return b"".join(blobs)
        offsets = new


def dyld_walk(trie, name):
    """As dyld's MachOLoaded::trieWalk does it, byte by byte."""
    p, s = 0, name.encode() + b"\0"

    def number(p):
        n = k = 0
        while True:
            n |= (trie[p] & 127) << k
            p, k = p + 1, k + 7
            if trie[p - 1] < 128:
                return n, p
    while p < len(trie):
        size, p = number(p)
        if s[0] == 0 and size:
            return number(p)[0]
        p += size
        left, p, follow = trie[p], p + 1, 0
        while left:
            wrong, k = False, 0
            while trie[p]:
                if not wrong:
                    wrong = k >= len(s) or trie[p] != s[k]
                    k += 1
                p += 1
            n, p = number(p + 1)
            left -= 1
            if not wrong:
                follow, s = n, s[k:]
                break
        if not follow:
            return None
        p = follow
    return None


class Lib:
    def __init__(self, name, part, links=(), code=3, strings=(), data=0x500, points=()):
        self.name, self.part, self.links, self.code, self.strings, self.data, self.points = name, part, links, code, strings, data, points


def sign(body):
    hashes = b"".join(hashlib.sha256(body[a:a + PAGE]).digest() for a in range(0, len(body), PAGE))
    name = b"com.apple.dyld.cache.x86_64h\0"
    first = 88 + len(name) + 64
    head = struct.pack(">9I4B", 0xFADE0C02, first + len(hashes), 0x20400, 2, first, 88, 2, len(body) // PAGE, len(body), 32, 2, 0, 12)
    directory = head.ljust(88, b"\0") + name + bytes(64) + hashes
    return struct.pack(">5I", 0xFADE0CC0, 20 + len(directory), 1, 0, 20) + directory


def build(folder, libs, aliases, programs):
    """The parts' bytes, and for each library its segments and tables as address ranges."""
    parts, about = [], {}
    for number in range(2):
        mine, at = [x for x in libs if x.part == number], 2 * PAGE
        base = BASE + number * STEP
        for x in mine:
            x.text, x.text_size = base + at, x.code * PAGE + 0x321
            x.string_at = x.text + x.text_size - sum(len(s) + 1 for s in x.strings)
            at = up(at + x.text_size)
        text_end = at
        data_base, off = base + 0x4000000, text_end
        for x in mine:
            x.data_at = data_base + (off - text_end)
            off = up(off + x.data, 64)
        data_end = up(off)
        parts.append(dict(mine=mine, base=base, text_end=text_end, data_base=data_base, data_end=data_end, link_base=base + 0x8000000))
    for part in parts:
        body, link, pool = bytearray(part["data_end"]), bytearray(), bytearray(b"\0")
        starts = [0x4000] * ((part["data_end"] - part["text_end"]) // PAGE)
        rebases = {}
        for x in part["mine"]:
            at = x.text - part["base"]
            body[at:at + x.text_size] = rnd.randbytes(x.text_size)
            strings = b"".join(s.encode() + b"\0" for s in x.strings)
            body[x.string_at - part["base"]:x.string_at - part["base"] + len(strings)] = strings
            at = x.data_at - part["data_base"] + part["text_end"]
            body[at:at + x.data] = rnd.randbytes(x.data)
        symbols, exports, functions = {}, {}, {}
        for x in part["mine"]:
            symbols[x], table = len(link), b""
            x.symbols = ["_%s_%d_%s" % (os.path.basename(x.name), k, "x" * rnd.randrange(200)) for k in range(40)]
            for s in x.symbols:
                table += struct.pack("<I2BHQ", len(pool), 0xF, 1, 0, x.text)
                pool += s.encode() + b"\0"
            link += table
        for x in part["mine"]:
            exports[x] = len(link), 3000
            functions[x] = len(link) + 3000, 1111
            link += rnd.randbytes(4111 + 5)
        part["tries"] = {}
        if part is parts[0]:
            names = {x.name: i for i, x in enumerate(libs)} | {a: [x.name for x in libs].index(n) for a, n in aliases.items()}
            for what, trie in (("dylibs", make_trie(names)), ("programs", make_trie({p: 777 + i for i, p in enumerate(programs)}))):
                part["tries"][what] = part["link_base"] + len(link), len(trie)
                link += trie
        pool_at = up(len(link), 8)
        link = link.ljust(pool_at, b"\0") + pool
        for x in part["mine"]:
            for offset, target in x.points:
                rebases[x.data_at + offset - part["data_base"]] = target(parts, x) - BASE
        for page in range(len(starts)):
            cells = sorted(o for o in rebases if o // PAGE == page)
            for o, after in zip(cells, cells[1:] + [None]):
                at = part["text_end"] + o
                body[at:at + 8] = struct.pack("<Q", rebases[o] | ((after - o) // 4 << 40 if after else 0))
            if cells:
                starts[page] = cells[0] % PAGE // 4
            else:
                continue
        slide_at = up(len(link), 8)
        link = link.ljust(slide_at, b"\0")
        link += struct.pack("<6I2Q", 2, PAGE, 40, len(starts), 40 + 2 * len(starts), 0, MASK, BASE) + struct.pack("<%dH" % len(starts), *starts)
        file_at = part["data_end"]
        for x in part["mine"]:
            sections = struct.pack("<16s16s2Q8I", b"__cstring", b"__TEXT", x.string_at, x.text + x.text_size - x.string_at, *[0] * 8)
            commands = [struct.pack("<2I16s4Q4I", 0x19, 152, b"__TEXT", x.text, x.text_size, 0, x.text_size, 5, 5, 1, 0) + sections,
                        struct.pack("<2I16s4Q4I", 0x19, 72, b"__DATA", x.data_at, x.data, 0, x.data, 3, 3, 0, 0),
                        struct.pack("<2I16s4Q4I", 0x19, 72, b"__LINKEDIT", part["link_base"], up(len(link)), file_at, up(len(link)), 1, 1, 0, 0),
                        struct.pack("<6I", 2, 24, file_at + symbols[x], 40, file_at + pool_at, len(pool)),
                        struct.pack("<4I", 0x80000033, 16, file_at + exports[x][0], exports[x][1]),
                        struct.pack("<4I", 0x26, 16, file_at + functions[x][0], functions[x][1])]
            for kind, name in x.links:
                n = up(24 + len(name) + 1, 8)
                commands.append(struct.pack("<6I", kind, n, 24, 0, 0, 0) + name.encode().ljust(n - 24, b"\0"))
            blob = b"".join(commands)
            head = struct.pack("<8I", 0xFEEDFACF, 0x1000007, 8, 6, len(commands), len(blob), 0, 0) + blob
            at = x.text - part["base"]
            body[at:at + len(head)] = head
            about[x.name] = dict(segments=[(x.text, x.text_size), (x.data_at, x.data)], symbols=part["link_base"] + symbols[x],
                                 pool=part["link_base"] + pool_at, names=x.symbols,
                                 tables=[(part["link_base"] + a, n) for a, n in ((symbols[x], 640), exports[x], functions[x])])
        part["body"], part["link"], part["slide"] = body, link.ljust(up(len(link)), b"\0"), slide_at
    for number, part in enumerate(parts):
        size, end, body = len(part["link"]), part["data_end"], part["body"]
        head = bytearray(PAGE * 2)
        maps = [(part["base"], part["text_end"], 0, 5, 5), (part["data_base"], end - part["text_end"], part["text_end"], 3, 3), (part["link_base"], size, end, 1, 1)]
        head[:16], head[0x58:0x68] = b"dyld_v1 x86_64h\0", bytes([number + 1] * 16)
        struct.pack_into("<2I", head, 0x10, 0x210, 3)
        struct.pack_into("<2Q", head, 0x28, end + size, 1 << 16)
        for i, m in enumerate(maps):
            struct.pack_into("<3Q2I", head, 0x210 + 32 * i, *m)
            slide = (end + part["slide"], 40) if i == 1 else (0, 0)
            struct.pack_into("<6Q2I", head, 0x300 + 56 * i, *m[:3], *slide, 0, *m[3:])
        struct.pack_into("<2I", head, 0x138, 0x300, 3)
        if number == 0:
            struct.pack_into("<2Q", head, 0x108, *part["tries"]["dylibs"])
            struct.pack_into("<QI", head, 0x160, *part["tries"]["programs"])
            struct.pack_into("<2I", head, 0x188, 0x400, 1)
            struct.pack_into("<16sQ32s", head, 0x400, bytes([2] * 16), STEP, b".01")
            struct.pack_into("<2I", head, 0x1C0, 0x500, len(libs))
            names = 0x500 + 32 * len(libs)
            for i, x in enumerate(libs):
                struct.pack_into("<3Q2I", head, 0x500 + 32 * i, x.text, 0, 0, names, 0)
                head[names:names + len(x.name)] = x.name.encode()
                names += len(x.name) + 1
            assert names < len(head)
        body[:len(head)] = head
        full = bytes(body) + bytes(part["link"])
        with open(folder + "/dyld_shared_cache_x86_64h" + ("" if number == 0 else ".01"), "wb") as f:
            f.write(full + sign(full).ljust(1 << 16, b"\0"))
    with open(folder + "/dyld_shared_cache_x86_64h.map", "w") as f:
        f.write("mapping EX\n" + "".join("%s\n\t__TEXT %#x\n" % (x.name, x.text) for x in libs))
    return about


class Read:
    def __init__(self, folder):
        self.parts = [open(folder + "/dyld_shared_cache_x86_64h" + s, "rb").read() for s in ("", ".01")]

    def get(self, address, size):
        for data in self.parts:
            for i in range(3):
                start, n, off = struct.unpack_from("<3Q", data, 0x210 + 32 * i)
                if start <= address < start + n:
                    return data[off + address - start:off + address - start + size]
        raise AssertionError(hex(address))


def program(path, links):
    blob = b"".join(struct.pack("<6I", kind, 24 + up(len(n) + 1, 8), 24, 0, 0, 0) + n.encode().ljust(up(len(n) + 1, 8), b"\0") for kind, n in links)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(struct.pack("<8I", 0xFEEDFACF, 0x1000007, 3, 2, len(links), len(blob), 0, 0) + blob)


def main(hostfs):
    work = tempfile.mkdtemp(prefix="slimcache")
    try:
        check(work, hostfs)
    finally:
        shutil.rmtree(work)


def check(work, hostfs):
    source, out, root = work + "/cache", work + "/out", work + "/root"
    os.makedirs(source)
    n = {k: FW % (k, k) for k in "Asked Reexported Weak Upward Strings Cut Named CutToo Far".split()}
    system, prefix, longer = "/usr/lib/libSystem.B.dylib", "/usr/lib/libcut", "/usr/lib/libcutter.dylib"

    def string(name, k):
        def target(parts, _):
            x = next(x for p in parts for x in p["mine"] if x.name == name)
            return x.string_at + k
        return target

    def code_of(name):
        return lambda parts, _: next(x.text + 0x5000 for p in parts for x in p["mine"] if x.name == name)

    def own(_, x):
        return x.text + 64
    libs = [Lib(system, 0, code=2), Lib(n["Cut"], 0, [(LOAD, system)], code=40, data=5 * PAGE, points=[(8, own), (PAGE + 8, string(n["CutToo"], 0))]),
            Lib(n["Asked"], 0, [(LOAD, system), (WEAK, n["Weak"]), (REEXPORT, n["Reexported"]), (WEAK, "/usr/lib/libnowhere.dylib")], strings=["hello", n["Named"]],
                data=0x4E0, points=[(0x4E8, code_of(n["Far"])), (16, own), (0x100, string(n["Strings"], 0)), (0x180, own)]),
            Lib(n["Strings"], 1, [(LOAD, system)], code=30, strings=["shared string"], data=3 * PAGE), Lib(prefix, 0, [(LOAD, system)], code=9),
            Lib(n["Reexported"], 1, [(UPWARD, n["Upward"])], points=[(0, own)]), Lib(n["CutToo"], 1, [(LOAD, n["Cut"])], code=50, strings=["x"], data=0x900),
            Lib(n["Weak"], 1, [(LOAD, system)]), Lib(n["Upward"], 0, [(LOAD, longer)]), Lib(longer, 1), Lib(n["Named"], 1, code=20), Lib(n["Far"], 1, code=20)]
    aliases = {"/System/Library/Frameworks/%s.framework/%s" % (k, k): n[k] for k in n}
    about = build(source, libs, aliases, ["/bin/good", "/bin/weakly", "/bin/bad", "/bin/absent"])
    program(root + "/bin/good", [(LOAD, system), (LOAD, n["Weak"])])
    program(root + "/bin/weakly", [(LOAD, system), (WEAK, "/usr/lib/libnowhere.dylib")])
    program(root + "/bin/bad", [(LOAD, system), (LOAD, n["Far"])])
    with open(work + "/keep", "w") as f:
        f.write("/System/Library/Frameworks/Asked.framework/Asked\tby xcodebuild\nNotThere\n")
    tool = [sys.executable, HERE + "/slimcache.py"]
    said = subprocess.run(tool + [source + "/dyld_shared_cache_x86_64h", work + "/keep", "-o", out, "--copy", "--root", root], check=True, capture_output=True, text=True).stdout
    print(said, end="")

    keep = {system, longer, n["Asked"], n["Reexported"], n["Weak"], n["Upward"]}
    cut = {x.name for x in libs} - keep
    state = dict((line.split("\t")[1], line.split("\t")[0]) for line in open(out + "/libraries.tsv"))
    assert {k for k, v in state.items() if v == "kept"} == keep and {k for k, v in state.items() if v == "cut"} == cut
    assert open(out + "/named.tsv").read() == "%s\t%s\n" % (n["Named"], n["Asked"])
    assert "2 of 4 kept" in said and "asked for, but not in this cache: 1" in said and "for " + n["Asked"] in said and "which stay holes: 1" in said
    assert "pages of " + n["Far"] not in said

    old, new = Read(source), Read(out + "/dyld")
    for name in keep:
        for at, size in about[name]["segments"] + about[name]["tables"]:
            assert old.get(at, size) == new.get(at, size), name
        for k, symbol in enumerate(about[name]["names"]):
            strx, = struct.unpack("<I", new.get(about[name]["symbols"] + 16 * k, 4))
            assert new.get(about[name]["pool"] + strx, len(symbol) + 1) == symbol.encode() + b"\0"
    for name in cut:
        text, size = about[name]["segments"][0]
        assert new.get(text, PAGE) == bytes(PAGE)
        assert old.get(text, size).count(0) < size // 2 < new.get(text, size).count(0)
    strings = next(x for x in libs if x.name == n["Strings"])
    assert new.get(strings.string_at, 14) == b"shared string\0"
    toos = next(x for x in libs if x.name == n["CutToo"])
    assert new.get(toos.string_at, 2) == b"\0\0"

    at, size = struct.unpack_from("<2Q", new.parts[0], 0x108)
    trie = new.get(at, size)
    for i, x in enumerate(libs):
        for name in [x.name] + [a for a, t in aliases.items() if t == x.name]:
            assert dyld_walk(old.get(at, size), name) == i
            assert dyld_walk(trie, name) == (i if x.name in keep else None), name
    at, size = struct.unpack_from("<QI", new.parts[0], 0x160)
    assert [dyld_walk(new.get(at, size), "/bin/" + p) for p in ("good", "weakly", "bad", "absent")] == [777, 778, None, None]

    ranges = [line.split("\t") for line in open(out + "/ranges.tsv")]
    changed = 0
    for suffix, a, b in zip(("", ".01"), old.parts, new.parts):
        stay = {p for name, at, size in ranges if name.endswith("h" + suffix) for p in range(int(at) // PAGE, (int(at) + int(size)) // PAGE)}
        assert len(a) == len(b)
        end = struct.unpack_from("<Q", b, 0x28)[0]
        first = end + 20 + struct.unpack_from(">I", b, end + 20 + 16)[0]
        for p in range(len(b) // PAGE):
            page = b[p * PAGE:p * PAGE + PAGE]
            if p not in stay:
                assert page == bytes(PAGE)
                continue
            if p < end // PAGE:
                assert hashlib.sha256(page).digest() == b[first + 32 * p:first + 32 * p + 32]
                changed += page != a[p * PAGE:p * PAGE + PAGE]
    assert 1 <= changed <= 2
    before, after = (sum(os.stat(d + "/dyld_shared_cache_x86_64h" + s).st_blocks for s in ("", ".01")) for d in (source, out + "/dyld"))
    assert after < before * 0.6, (before, after)

    with open(work + "/dyld.log", "w") as f:
        f.write("dyld[7]: Library not loaded: /System/Library/Frameworks/Far.framework/Far\n  Reason: tried: '%s' (no such file, not in dyld cache)\n" % n["Weak"])
    base, slid = 0x7FF812340000, 0x12340000
    with open(work + "/crash.ips", "w") as f:
        f.write('{"app_name":"x"}\n' + json.dumps({"sharedCache": {"base": base}, "usedImages": [{"base": about[n["Cut"]]["segments"][0][0] + slid}, {"base": about[n["Asked"]]["segments"][0][0] + slid}],
                                                   "threads": [{"frames": [{"imageIndex": 0, "imageOffset": 9000}, {"imageIndex": 1, "imageOffset": 5}]}]}))
    asked = subprocess.run(tool + ["whose", out + "/dyld/cut-libraries.txt", work + "/dyld.log", work + "/crash.ips"], capture_output=True, text=True)
    assert asked.returncode == 1 and sorted(line.split(": ", 1)[1] for line in asked.stdout.splitlines()) == [
        "cut library code was run: " + n["Cut"], "cut library is named: " + n["Far"]], asked

    soft = subprocess.run(tool + [source + "/dyld_shared_cache_x86_64h", work + "/keep", "-o", work + "/soft", "--soft"], check=True, capture_output=True, text=True).stdout
    assert "libraries: 7 of 12 kept" in soft and "programs with a start prepared by Apple: 0 of 4" in soft and not os.path.exists(work + "/soft/dyld")

    if hostfs:
        with open(work + "/spec", "w") as f:
            f.write("cache\t%s\t/System/Library/dyld\n" % (out + "/dyld"))
        for what in ("map", "image"):
            done = subprocess.run([hostfs, what, work + "/spec", work + "/disk." + what], check=True, capture_output=True, text=True, env=dict(os.environ, CACHE_HASHES="all"))
            assert "keeps its signature" not in done.stderr, done.stderr
            disk = json.loads(done.stdout)["disk"]
            print("hostfs %s: a disk of %.1f MB, %.1f MB on this one" % (what, disk / 1e6, os.stat(work + "/disk." + what).st_blocks * 512 / 1e6), done.stdout.strip())
        subprocess.run([hostfs, "copy", work + "/disk.map", work + "/copied"], check=True)
        assert open(work + "/copied", "rb").read() == open(work + "/disk.image", "rb").read()
        with open(work + "/disk.image", "rb") as f:
            image = f.read()
        for part in new.parts:
            start = struct.unpack_from("<Q", part, 0x28)[0]
            assert part[PAGE:start] in image
    print("ok")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else None)
