#!/usr/bin/env python3
"""entitled.py FOLDER... | --image BUILD FOLDER... [--part K/N]: every program whose signature asks for something about virtual machines, with what it asks for.
Reads signatures only. A folder is one of this machine; --image reads the system disk of a restore image on Apple's server by range, with the scripts of compat/virtualmac1 on PYTHONPATH.
"""
import concurrent.futures, os, plistlib, re, struct, sys

WANTED = re.compile(r"virtuali[sz]ation|hypervisor|com\.apple\.vm\.|virtual-?machine|emulat|rosetta", re.I)
CPUS = {0x01000007: "x86_64", 0x0100000C: "arm64", 7: "i386"}


def programs(read, size):
    head = read(0, 4096)
    if head[:4] == b"\xca\xfe\xba\xbe" and 0 < struct.unpack_from(">I", head, 4)[0] < 20:
        for i in range(struct.unpack_from(">I", head, 4)[0]):
            cpu, sub, at, _, _ = struct.unpack_from(">5I", head, 8 + 20 * i)
            yield CPUS.get(cpu, hex(cpu)) + ("e" if cpu == 0x0100000C and sub & 0xFF == 2 else ""), at, read(at, 32)
    elif head[:4] == b"\xcf\xfa\xed\xfe":
        cpu, sub = struct.unpack_from("<2I", head, 4)
        yield CPUS.get(cpu, hex(cpu)) + ("e" if cpu == 0x0100000C and sub & 0xFF == 2 else ""), 0, head


def rights(read, size):
    out = {}
    for arch, at, head in programs(read, size):
        if head[:4] != b"\xcf\xfa\xed\xfe" or struct.unpack_from("<I", head, 12)[0] != 2:
            continue
        n, l = struct.unpack_from("<2I", head, 16)
        c, p = read(at + 32, l), 0
        for _ in range(n):
            cmd, s = struct.unpack_from("<2I", c, p)
            if cmd == 0x1D:
                off, _ = struct.unpack_from("<2I", c, p + 8)
                top = read(at + off, 12)
                if top[:4] != b"\xfa\xde\x0c\xc0":
                    break
                k, = struct.unpack_from(">I", top, 8)
                index = read(at + off + 12, 8 * k)
                for slot, o in struct.iter_unpack(">2I", index):
                    if slot == 5:
                        m, z = struct.unpack(">2I", read(at + off + o, 8))
                        if m == 0xFADE7171:
                            try:
                                out[arch] = plistlib.loads(read(at + off + o + 8, z - 8))
                            except Exception as e:
                                out[arch] = {"unreadable": repr(e)[:80]}
                break
            p += s
    return out


def tell(name, r):
    said = {}
    for arch, e in r.items():
        w = {k: v for k, v in e.items() if WANTED.search(k) or WANTED.search(str(v))}
        if w:
            said.setdefault(repr({k: w[k] for k in sorted(w)}), []).append(arch)
    return "".join("ENTITLED %s %s %s\n" % (name, "+".join(a), t[:1800]) for t, a in said.items())


def local(folder):
    for top, _, files in os.walk(folder):
        for f in files:
            p = os.path.join(top, f)
            try:
                s = os.lstat(p)
                if s.st_mode & 0o170000 == 0o100000 and s.st_size > 4096 and not f.endswith((".dylib", ".png", ".strings", ".h", ".plist")):
                    yield p, s.st_size
            except OSError:
                pass


def one_local(item):
    p, size = item
    try:
        with open(p, "rb") as f:
            def read(at, n):
                f.seek(at)
                return f.read(n)
            return tell(p, rights(read, size))
    except (OSError, struct.error):
        return ""


def main():
    a = sys.argv[1:]
    seen = 0
    if a[0] != "--image":
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            for folder in a:
                for t in pool.map(one_local, local(folder), chunksize=64):
                    seen += 1
                    sys.stdout.write(t)
        print("ENTITLED looked at", seen, "files in", *a)
        return
    from apfs import File
    from look import volume, cryptex
    build, a = a[1], a[2:]
    part, of = 0, 1
    if a[-2:-1] == ["--part"]:
        part, of = map(int, a[-1].split("/"))
        a = a[:-2]
    e, im, v = volume(build)
    print("##", e["version"], e["build"], flush=True)
    bad = 0
    for which in ("system", "cryptex"):
        if which == "cryptex":
            v = cryptex(im)
            if not v:
                break
        for folder in a:
            try:
                oid, _ = v.find(folder)
            except FileNotFoundError:
                print("ENTITLED none", which, folder)
                continue
            k = 0
            for p, o, kind in v.walk(folder):
                if kind != 8 or p.endswith((".dylib", ".png", ".strings", ".h", ".plist", ".car", ".nib", ".py", ".loctable")) or "." in p.rsplit("/", 1)[1] and p.rsplit(".", 1)[1].lower() in ("json", "txt", "icns", "db", "bin", "tiff", "pdf", "metallib", "aiff", "ttc", "ttf", "otf"):
                    continue
                try:
                    r = next(iter(v.records(o, 3)))[1]
                    if not struct.unpack_from("<H", r, 80)[0] & 0o111:
                        continue
                    k += 1
                    if k % of != part:
                        continue
                    f = File(v, o)
                    if f.size < 4096:
                        continue
                    seen += 1
                    sys.stdout.write(tell(which + ":" + p, rights(f.read, f.size)))
                    sys.stdout.flush()
                except (ValueError, KeyError, struct.error, IndexError, StopIteration, OSError) as x:
                    bad += 1
                    if bad < 6:
                        print("not read", p, repr(x)[:100])
    print("ENTITLED looked at", seen, "programs,", bad, "not read,", im.read >> 20, "MB")


if __name__ == "__main__":
    main()
