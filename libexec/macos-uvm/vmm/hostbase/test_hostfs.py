#!/usr/bin/env python3
"""Tests hostfs on Linux or macOS: test_hostfs.py HOSTFS. Makes a map and an image of the same files,
compares them byte for byte, and reads the volume back with a small HFS+ reader of its own.
With fsck.hfsplus (Debian's hfsprogs) it is checked by Apple's fsck_hfs too."""
import hashlib, json, os, random, shutil, stat, struct, subprocess, sys, tempfile, unicodedata

HEAD, RUN, FILE = struct.Struct("<8s7Q"), struct.Struct("<3Q2I"), struct.Struct("<4Q")
PART = 1 << 20


def flat(path):
    """The disk that a map describes."""
    data = open(path, "rb").read()
    magic, disk, nruns, runs, nfiles, files, names, _ = HEAD.unpack_from(data)
    assert magic == b"UVMMAP1\0"
    out, last = bytearray(disk), 0
    for i in range(nruns):
        at, size, where, file, _ = RUN.unpack_from(data, runs + i * RUN.size)
        assert at >= last and at + size <= disk
        last = at + size
        if file:
            name, length, mtime, _ = FILE.unpack_from(data, files + (file - 1) * FILE.size)
            source = data[names + name:data.index(b"\0", names + name)].decode()
            assert os.stat(source).st_mtime_ns == mtime and os.path.getsize(source) == length
            with open(source, "rb") as f:
                f.seek(where)
                out[at:at + size] = f.read(size)
        else:
            out[at:at + size] = data[where:where + size]
    return bytes(out)


class Volume:
    def __init__(self, disk):
        first, last = struct.unpack_from("<2Q", disk, 1024 + 32)
        self.v = disk[first * 512:(last + 1) * 512]
        assert self.v[1024:1026] == b"H+" and self.v[1024:1536] == self.v[-1024:-512]
        self.block, self.total = struct.unpack_from(">2I", self.v, 1024 + 40)
        assert self.block * self.total == len(self.v)
        self.free, self.next = struct.unpack_from(">2I", self.v, 1024 + 48)
        bits = "".join("{:08b}".format(b) for b in self.fork(1024 + 112))
        assert "1" not in bits[self.total:] and bits[:self.total].count("0") == self.free
        assert not self.free or bits[self.next:self.next + self.free] == "0" * self.free
        self.cat = self.fork(1024 + 272)
        depth, self.root, records, first, last, self.size = struct.unpack_from(">H4IH", self.cat, 14)
        self.leaves = {}
        node, seen = first, 0
        while node:
            for key, value in self.records(node):
                self.leaves[key] = value
                seen += 1
            assert node != last or not struct.unpack_from(">I", self.cat, node * self.size)[0]
            node = struct.unpack_from(">I", self.cat, node * self.size)[0]
        assert seen == records == len(self.leaves)

    def fork(self, at, raw=None):
        size, _, blocks, start, count = struct.unpack_from(">QIIII", raw or self.v, at)
        assert blocks == count
        return self.v[start * self.block:start * self.block + size]

    def records(self, node):
        n = self.cat[node * self.size:(node + 1) * self.size]
        for i in range(struct.unpack_from(">H", n, 10)[0]):
            at = struct.unpack_from(">H", n, self.size - 2 * (i + 1))[0]
            length, parent, chars = struct.unpack_from(">HIH", n, at)
            assert length == 6 + 2 * chars
            end = struct.unpack_from(">H", n, self.size - 2 * (i + 2))[0]
            yield (parent, n[at + 8:at + 8 + 2 * chars].decode("utf-16-be")), n[at + 2 + length:end]

    def lookup(self, parent, name):
        """From the top of the tree, as the kernel does it."""
        def order(key):
            return key[0], [ord(c.lower()) for c in key[1]]
        node = self.root
        while True:
            found = None
            for key, value in self.records(node):
                if order(key) <= order((parent, name)):
                    found = key, value
            if self.cat[node * self.size + 8] == 0xFF:
                assert found and order(found[0]) == order((parent, name)), (parent, name, found and found[0])
                return found[1]
            node = struct.unpack(">I", found[1])[0]

    def tree(self, parent=2, path=""):
        kids = [(k[1], v) for k, v in self.leaves.items() if k[0] == parent and k[1]]
        for name, value in kids:
            assert self.lookup(parent, name) == value == self.lookup(parent, name.upper())
            kind, _, count, number = struct.unpack_from(">2H2I", value)
            mode = struct.unpack_from(">H", value, 42)[0]
            here = path + "/" + name.replace("/", ":")
            assert struct.unpack_from(">HHI", self.leaves[number, ""]) == (kind + 2, 0, parent)
            if kind == 1:
                yield here, mode, None
                below = list(self.tree(number, here))
                assert count == sum(1 for p, _, _ in below if p.count("/") == here.count("/") + 1)
                yield from below
            else:
                yield here, mode, self.fork(88, value)


TEXT, CHECK, NETWORK = 0x5000, 0x5a10, b"/usr/lib/libnetwork.dylib\0"


def library():
    """libsystem_info as far as hostfs.c looks at it: a function that loads libnetwork at CHECK, from address 1 << 32 on."""
    base, strings = 1 << 32, 0x6800
    section = lambda name, at, size: struct.pack("<16s16s2Q8I", name, b"__TEXT", base + at, size, 0, 0, 0, 0, 0, 0, 0, 0)
    parts = section(b"__text", TEXT, 0x1000) + section(b"__cstring", strings, 0x100)
    head = struct.pack("<8I", 0xFEEDFACF, 0x1000007, 8, 6, 2, 0, 0, 0) + struct.pack("<2I", 0x1B, 24) + bytes(16)
    head += struct.pack("<2I16s4Q4I", 0x19, 72 + len(parts), b"__TEXT", base, 0x3000, 0, 0x3000, 5, 5, 2, 0) + parts
    text = bytearray(b"\xcc" * 0x1000)
    code = b"\x55\x48\x89\xe5\x41\x57" + b"\x90" * 90 + b"\x48\x8d\x3d"
    text[CHECK - TEXT - 16:CHECK - TEXT - 12] = code[:4]
    text[CHECK - TEXT:CHECK - TEXT + len(code)] = code
    struct.pack_into("<i", text, CHECK - TEXT + len(code), strings + 16 - (CHECK + len(code) + 4))
    return head, bytes(text), (b"Opening".ljust(16, b"\0") + NETWORK).ljust(0x100, b"\0")


def cache(rnd, pages=700, lookup=False):
    """A file with the parts of a dyld cache that resign.py looks at, and with LOOKUP also library()."""
    at = pages * 4096
    data = bytearray(b"dyld_v1 x86_64h\0".ljust(at, b"\0"))
    struct.pack_into("<2I", data, 0x10, 0x200, 2)
    struct.pack_into("<3Q2I3Q2I", data, 0x200, 1 << 32, 8 * 4096, 0, 5, 5, 2 << 32, at - 8 * 4096, 8 * 4096, 1, 1)
    data[4096:] = rnd.randbytes(at - 4096)
    if lookup:
        head, text, strings = library()
        struct.pack_into("<2I", data, 0x1C0, 0x4000, 2)
        struct.pack_into("<3Q2I3Q2I", data, 0x4000, 5 << 32, 0, 0, 0x4100, 0, (1 << 32) + 0x1000, 0, 0, 0x4200, 0)
        data[0x4100:0x4110], data[0x4200:0x4230] = b"/usr/lib/other\0\0", b"/usr/lib/system/libsystem_info.dylib".ljust(48, b"\0")
        data[0x1000:0x1000 + len(head)], data[TEXT:TEXT + len(text)], data[0x6800:0x6900] = head, text, strings
    name = b"com.apple.dyld.cache.x86_64h\0"
    hashes = b"".join(hashlib.sha256(bytes(data[i * 4096:(i + 1) * 4096])).digest() for i in range(pages))
    first = 44 + len(name)
    cd = struct.pack(">9I4BI", 0xFADE0C02, first + len(hashes), 0x20100, 2, first, 44, 0, pages, at, 32, 2, 0, 12, 0) + name + hashes
    blob = struct.pack(">5I", 0xFADE0CC0, 20 + len(cd), 1, 0, 20) + cd
    struct.pack_into("<2Q", data, 0x28, at, len(blob))
    return bytes(data) + blob


FIXED = "5d957b87d85b2317c1012767d093342d16c5689b27109d1d950f79645f1a0fd2"


def same_system(hostfs):
    """Two Macs with one macOS: other times and folders, names made in another order, and another version of what we add to it."""
    work = tempfile.mkdtemp()

    def system(mac, spec="", change=None, names=range(400)):
        top = os.path.join(work, mac)
        os.makedirs(top + "/usr/lib")
        for i in names:
            with open("%s/usr/lib/%s%d" % (top, "Ab_z"[i % 4], i), "w") as f:
                f.write("x" * i)
        os.symlink("lib/A0", top + "/usr/link")
        if change:
            change(top)
        for i, (folder, _, files) in enumerate(os.walk(top)):
            for j, name in enumerate(files + ["."]):
                os.utime(os.path.join(folder, name), (len(mac) * 1000 + i * j, len(mac) * 5000 + i + j), follow_symlinks=False)
        with open(work + "/spec", "w") as f:
            f.write("volume\tuvm\ntree\t%s\t/\nsystem\n%s" % (top, spec))
        return json.loads(subprocess.check_output([hostfs, "map", work + "/spec", work + "/map"]))["system"]

    def longer(top):
        with open(top + "/usr/lib/A0", "w") as f:
            f.write("changed")

    def target(top):
        os.remove(top + "/usr/link")
        os.symlink("lib/A4", top + "/usr/link")

    one = system("one")
    assert one == system("other", "room\t32\ndrop\t/usr/lib/A4\ndir\t/more\nours\nlink\t/usr/lib/b1\tA0\n", names=reversed(range(400)))
    changes = [longer, target, lambda top: os.chmod(top + "/usr/lib/A0", 0o755), lambda top: os.rename(top + "/usr/lib/A0", top + "/usr/lib/A"),
               lambda top: os.remove(top + "/usr/lib/A0"), lambda top: os.mkdir(top + "/usr/lib/new")]
    got = {system("changed%d" % i, change=c) for i, c in enumerate(changes)}
    assert len(got | {one}) == len(changes) + 1, got
    top = work + "/fixed"
    os.makedirs(top + "/bin/B")
    for name, data in (("bin/tool", b"12345"), ("bin/B/a", b""), ("z", b"zz")):
        with open(os.path.join(top, name), "wb") as f:
            f.write(data)
        os.chmod(os.path.join(top, name), 0o644)
    os.symlink("tool", top + "/bin/link")
    for name in ("", "bin", "bin/B"):
        os.chmod(os.path.join(top, name), 0o755)
    with open(work + "/spec", "w") as f:
        f.write("owner\troot\ntree\t%s\t/\nsystem\n" % top)
    fixed = json.loads(subprocess.check_output([hostfs, "map", work + "/spec", work + "/map"]))["system"]
    assert fixed == FIXED, "hostfs makes \"system\" another way: images that a released uvm built from: host would be refused (%s)" % fixed
    print("hostfs: the same system on two Macs has one hash, whatever its times, and %d changed ones have others" % len(changes))
    shutil.rmtree(work)


def fsck(path, volume):
    with open(path, "wb") as f:
        f.write(volume)
    if not shutil.which("fsck.hfsplus"):
        return False
    # With -n Debian's 540.1.linux3-6 calls every volume with a journal corrupt, its own new ones too, so those are repaired: nothing may change.
    journal = volume[1024 + 6] & 0x20
    check = subprocess.run(["fsck.hfsplus", "-y" if journal else "-n", "-f", "-d", path], capture_output=True, text=True)
    assert check.returncode == 0 and "appears to be OK" in check.stdout, check.stdout + check.stderr
    if journal:
        with open(path, "rb") as f:
            assert f.read() == volume, check.stdout
    return True


def written(work, volume):
    """Linux can write to HFS+, too: folders in the top one, and more files than the volume had."""
    os.mkdir(work + "/mnt")
    mount = ["sudo", "-n", "mount", "-t", "hfsplus", "-o", "loop", work + "/volume", work + "/mnt"]
    if sys.platform != "linux" or subprocess.run(mount, capture_output=True).returncode:
        return ""
    script = """set -e; export LC_ALL=C; cd "$1"; mkdir -p src/deep usr/local; echo x > src/deep/f; for i in $(seq 9000); do echo $i > "usr/local/file $i"; done
      dd if=/dev/zero of=src/big bs=1M count=100 status=none; rm usr/bin/tool; cat usr/local/file* | md5sum"""
    try:
        said = subprocess.check_output(["sudo", "-n", "sh", "-c", script, "sh", work + "/mnt"], text=True)
    finally:
        subprocess.check_call(["sudo", "-n", "umount", work + "/mnt"])
    want = hashlib.md5(b"".join(b"%d\n" % i for i in sorted(range(1, 9001), key=lambda i: "file %d" % i))).hexdigest()
    assert said.split()[0] == want, said
    with open(work + "/volume", "rb") as f:
        fsck(work + "/after", f.read())
    return ", written to by Linux"


def main(hostfs):
    work = tempfile.mkdtemp()
    src, rnd = os.path.join(work, "src"), random.Random(1)
    os.makedirs(src + "/usr/bin")
    os.makedirs(src + "/empty")
    expect = {"/usr": None, "/usr/bin": None, "/empty": None}
    def make(path, data, mode=0o644):
        with open(src + path, "wb") as f:
            f.write(data)
        os.chmod(src + path, mode)
        expect[path] = data
    make("/usr/bin/tool", rnd.randbytes(300_001), 0o4755)
    make("/usr/bin/[", b"x")
    make("/usr/bin/a:b", b"colon")
    make("/zero", b"")
    make("/usr/bin/page", rnd.randbytes(4096))
    make("/usr/bin/holes", b"\0" * 9000 + b"end")
    for i in range(3000):
        make("/usr/bin/%s%d" % (rnd.choice(["Name", "name-", "_n", "Z.", "z ", "a" * 200]), i), rnd.randbytes(rnd.randrange(50)))
    for name in ("ヒラギノ角ゴシック W0.ttc", "ヒラギノ丸ゴ ProN W4.ttc", "中文.txt", "Île.txt", "Zoë", "zoe", "ZOF"):
        make("/usr/bin/" + name, name.encode())
        expect[unicodedata.normalize("NFD", "/usr/bin/" + name)] = expect.pop("/usr/bin/" + name)
    for name in ("Straße", "ΑΒΓ"):
        make("/usr/bin/" + name, b"left out")
        del expect["/usr/bin/" + name]
    make("/dyld_shared_cache_x86_64h.01", cache(rnd))
    os.symlink("bin/tool", src + "/usr/link")
    expect["/usr/link"] = b"bin/tool"
    make("/private", b"no")
    os.chmod(src + "/private", 0o600)
    del expect["/private"]
    with open(work + "/spec", "w") as f:
        f.write("# comment\nvolume\tTest base\nroom\t5\ntree\t%s\t/\nfile\t%s\t/sbin/launchd\t755\nlink\t/etc\tprivate/etc\ndir\t/dev\t555\n"
                "file\t%s\t/USR/bin/[\ndrop\t/usr/bin/page\ndrop\t/nothing/here\n" % (src, src + "/usr/bin/tool", src + "/usr/bin/tool"))
    expect.update({"/sbin": None, "/sbin/launchd": expect["/usr/bin/tool"], "/etc": b"private/etc", "/dev": None,
                   "/usr/bin/[": expect["/usr/bin/tool"]})
    del expect["/usr/bin/page"]
    resign = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../recovery/resign.py")
    os.mkdir(work + "/cache")
    shutil.copy2(src + "/dyld_shared_cache_x86_64h.01", work + "/cache/")
    shutil.copy2(src + "/dyld_shared_cache_x86_64h.01", work + "/signed")
    with open(work + "/cache/dyld_shared_cache_x86_64h.map", "w") as f:
        f.write("text")
    subprocess.check_call([sys.executable, resign, work + "/signed"], stdout=subprocess.DEVNULL)
    looks = bytearray(cache(rnd, lookup=True))
    with open(work + "/cache/dyld_shared_cache_x86_64h", "wb") as f:
        f.write(looks)
    if os.environ.get("LIBNETWORK") != "1":
        looks[CHECK] = 0xC3
        expect.update({"/usr/local": None, "/usr/local/uvm": None, "/usr/local/uvm/changed": b"libnetwork\n"})
    with open(work + "/looks", "wb") as f:
        f.write(looks)
    subprocess.check_call([sys.executable, resign, work + "/looks"], stdout=subprocess.DEVNULL)
    with open(work + "/spec", "a") as f:
        f.write("cache\t%s\t/System/Library/dyld\n" % (work + "/cache"))
    expect.update({"/System": None, "/System/Library": None, "/System/Library/dyld": None,
                   "/System/Library/dyld/dyld_shared_cache_x86_64h.map": b"text",
                   "/System/Library/dyld/dyld_shared_cache_x86_64h": open(work + "/looks", "rb").read(),
                   "/System/Library/dyld/dyld_shared_cache_x86_64h.01": open(work + "/signed", "rb").read()})
    os.mkdir(work + "/own")
    with open(work + "/own/secret", "w") as f:
        f.write("mine")
    os.chmod(work + "/own/secret", 0o600)
    with open(work + "/spec", "a") as f:
        f.write("tree\t%s\t/own\tall\n" % (work + "/own"))
    expect.update({"/own": None, "/own/secret": b"mine"})
    said = [json.loads(subprocess.check_output([hostfs, kind, work + "/spec", work + "/" + kind])) for kind in ("map", "image")]
    assert said[0] == said[1], said
    assert said[0]["leftOut"] == {"private": 1, "names": 2}
    assert said[0]["changed"] == ([] if os.environ.get("LIBNETWORK") == "1" else ["libnetwork"])
    subprocess.check_call([hostfs, "copy", work + "/map", work + "/copy", work + "/sums"])
    listed = sorted({l.split("\t", 1)[1] for l in subprocess.check_output([hostfs, "list", work + "/map"], text=True).splitlines()})
    assert open(work + "/sums").read() == "".join("%s  %s\n" % (hashlib.sha256(open(f, "rb").read()).hexdigest(), f) for f in listed)
    disk = open(work + "/image", "rb").read()
    assert disk == flat(work + "/map") == open(work + "/copy", "rb").read()
    volume = Volume(disk)
    assert volume.free == 5 * 256
    got = {path: (mode, data) for path, mode, data in volume.tree()}
    wrong = [k for k in set(got) | set(expect) if k not in got or k not in expect or got[k][1] != expect[k]]
    assert not wrong, wrong
    assert got["/usr/bin/tool"][0] == stat.S_IFREG | 0o4755 and got["/sbin/launchd"][0] == stat.S_IFREG | 0o755
    assert got["/dev"][0] == stat.S_IFDIR | 0o555 and stat.S_ISLNK(got["/usr/link"][0])
    make("/usr/bin/tool", b"changed")
    assert subprocess.run([hostfs, "copy", work + "/map", work + "/late"], stderr=subprocess.DEVNULL).returncode
    agrees = fsck(work + "/volume", volume.v)
    print("hostfs: %d files, folders and links as expected%s" % (len(got), ", fsck_hfs agrees" if agrees else ""))
    make("/usr/bin/tool", expect["/sbin/launchd"], 0o4755)
    with open(work + "/spec", "a") as f:
        f.write("room\t300\n")
    subprocess.check_call([hostfs, "map", work + "/spec", work + "/map"], stdout=subprocess.DEVNULL)
    subprocess.check_call([hostfs, "image", work + "/spec", work + "/image"], stdout=subprocess.DEVNULL)
    assert open(work + "/image", "rb").read() == flat(work + "/map") and os.stat(work + "/image").st_blocks * 512 < 100 << 20
    roomy = Volume(open(work + "/image", "rb").read())
    assert {path: (mode, data) for path, mode, data in roomy.tree()} == got
    assert struct.unpack_from(">I", roomy.v, 1024 + 48)[0] == 300 * 256
    fsck(work + "/volume", roomy.v)
    print("hostfs: with free space" + written(work, roomy))
    with open(work + "/spec", "a") as f:
        f.write("journal\n")
    subprocess.check_call([hostfs, "map", work + "/spec", work + "/map"], stdout=subprocess.DEVNULL)
    subprocess.check_call([hostfs, "image", work + "/spec", work + "/image"], stdout=subprocess.DEVNULL)
    assert open(work + "/image", "rb").read() == flat(work + "/map")
    journaled = Volume(open(work + "/image", "rb").read())
    found = {path: (mode, data) for path, mode, data in journaled.tree()}
    info, journal = found.pop("/.journal_info_block")[1], found.pop("/.journal")[1]
    assert found == got and len(info) == 4096 and len(journal) == 8 << 20
    attributes, version, block = struct.unpack_from(">I4sI", journaled.v, 1024 + 4)
    flags, at, size = struct.unpack_from(">I32xQQ", journaled.v, block * 4096)
    assert attributes & 1 << 13 and version == b"HFSJ" and flags == 1 and size == len(journal)
    assert journaled.v[at:at + size] == journal and journaled.v[block * 4096:][:4096] == info
    magic, endian, start, end, size, _, checksum, sector, _ = struct.unpack_from("<IIQQQIIII", journal)
    total = 0
    for c in journal[:36] + bytes(4) + journal[40:44]:
        total = (total << 8 ^ (total + c)) & 0xffffffff
    assert (magic, endian, start, end, size, sector) == (0x4a4e4c78, 0x12345678, 512, 512, len(journal), 512) and checksum == total ^ 0xffffffff
    assert not any(journal[512:])
    fsck(work + "/volume", journaled.v)
    print("hostfs: with a journal")
    shutil.rmtree(work)


if __name__ == "__main__":
    same_system(os.path.abspath(sys.argv[1]))
    main(os.path.abspath(sys.argv[1]))
