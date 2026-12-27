#!/usr/bin/env python3
"""same.py BUILD: joins this release's kernel for the first Apple silicon Macs with the drivers that Apple joined it with, and compares the result with Apple's own collection."""
import collections, ctypes, pathlib, plistlib, struct, subprocess, sys, time
from info import segment
from kexts import arm64e, chosen, drivers
from look import volume
from parts import im4p


class Part(ctypes.Structure):
    _fields_ = [("id", ctypes.c_char_p), ("folder", ctypes.c_char_p), ("program", ctypes.c_char_p), ("exe", ctypes.c_char_p), ("exe_size", ctypes.c_size_t), ("about", ctypes.c_char_p), ("about_size", ctypes.c_size_t), ("loose", ctypes.c_int)]


LOOSE = {"com.apple.driver.AppleVPKeyStore"}  # 11.3's asks for seven names that nobody offers; only the check of certificates from Apple uses them


def library():
    subprocess.run(["cc", "-shared", "-fPIC", "-O2", "-g", "-D_GNU_SOURCE", "-Wall", "-Wextra", "-o", "/tmp/join.so", "join.c", "-lcrypto"], check=True)
    l = ctypes.CDLL("/tmp/join.so")
    l.join.restype = ctypes.c_void_p
    return l


def join(v, kernel, names, have, more=0):
    k = v.open("/System/Library/Kernels/" + kernel)
    sets = plistlib.dumps(plistlib.loads(segment(k, b"__LINKINFO").rstrip(b"\0")))
    parts = [Part(b"com.apple.kernel", b"/System/Library/Kernels", kernel.encode(), k, len(k), None, 0, 0)]
    for n in names:
        d = have[n]
        exe = arm64e(v.open(d["exe"])) if d["exe"] and "OSKernelResource" not in d["info"] else None
        about = plistlib.dumps(dict(d["info"], Room="x" * more) if n == "com.apple.kpi.bsd" else d["info"])
        parts.append(Part(n.encode(), d["path"].encode(), d["exe"][len(d["path"]) + 1:].encode() if d["exe"] else None, exe, len(exe or b""), about, len(about), n in LOOSE and "vmapple" in kernel))
    size, note = ctypes.c_size_t(), ctypes.create_string_buffer(2000)
    t = time.time()
    p = library().join((Part * len(parts))(*parts), len(parts), sets, len(sets), ctypes.byref(size), note, len(note))
    print(note.value.decode(), f"in {time.time() - t:.1f} s", flush=True)
    return ctypes.string_at(p, size.value) if p else sys.exit(1)


def segments(b, at=0):
    p, out = at + 32, {}
    for _ in range(struct.unpack_from("<I", b, at + 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c == 0x19:
            va, vs, fo, fs, _, _, n = struct.unpack_from("<4Q3I", b, p + 24)
            out[b[p + 8:p + 24].rstrip(b"\0").decode()] = (va, vs, fo, fs, [(b[p + 72 + 80 * i:p + 88 + 80 * i].rstrip(b"\0").decode(), *struct.unpack_from("<2QI", b, p + 104 + 80 * i)) for i in range(n)])
        p += s
    return out


def entries(b):
    p, out = 32, []
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c == 0x80000035:
            out.append((b[p + 32:p + s].split(b"\0")[0].decode(), struct.unpack_from("<Q", b, p + 16)[0]))
        p += s
    return out


def commands(b, at):
    p, out = at + 32, []
    for _ in range(struct.unpack_from("<I", b, at + 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        out.append((hex(c), s, b[p + 8:p + s].hex()[:120] if c != 0x19 else b[p + 8:p + 24].rstrip(b"\0").decode() + " %x %x %x %x" % struct.unpack_from("<4Q", b, p + 24)))
        p += s
    return out


if __name__ == "__main__":
    e, im, v = volume(sys.argv[1])
    a, _ = im4p(im.file(sorted(n for n in im.files if "kernelcache.release" in n)[0]))
    info = plistlib.loads(segment(a, b"__PRELINK_INFO").rstrip(b"\0"))["_PrelinkInfoDictionary"]
    have = drivers(v)
    b = join(v, "kernel.release.t8101", [x["CFBundleIdentifier"] for x in info if x["CFBundleIdentifier"] in have], have)
    A, B = segments(a), segments(b)
    b = join(v, "kernel.release.t8101", [x["CFBundleIdentifier"] for x in info if x["CFBundleIdentifier"] in have], have, A["__PRELINK_INFO"][1] - B["__PRELINK_INFO"][1])
    B = segments(b)
    for n in A:
        print(f"{n:16} Apple {A[n][0]:x} +{A[n][1]:x}, ours", f"{B[n][0]:x} +{B[n][1]:x}" if n in B else "none")
    ea, eb = entries(a), entries(b)
    print("same order", [x for x, _ in ea] == [x for x, _ in eb], len(ea), len(eb))
    print("same places", sum(x == y for x, y in zip(ea, eb)))
    i = [x for x, _ in ea].index("com.apple.iokit.IOPCIFamily")
    for q in (0, i):
        for x, y in zip(commands(a, ea[q][1]), commands(b, eb[q][1])):
            if x != y:
                print("A", x, "\nO", y)
    total = collections.Counter()
    shown = collections.Counter()
    for (n, pa), (_, pb) in zip(ea, eb):
        sa, sb = segments(a, pa), segments(b, pb)
        for g in sa:
            if g in ("__LINKEDIT", "__CTF"):
                continue
            for (s, va, size, off), (_, wa, _, woff) in zip(sa[g][4], sb[g][4]):
                if not off:
                    continue
                x, y = a[off:off + size], b[woff:woff + size]
                total["compared"] += size
                if x == y:
                    continue
                for q in range(0, size - 3, 4):
                    if x[q:q + 4] != y[q:q + 4]:
                        k = f"{g}/{s}"
                        total[k] += 1
                        shown[k] += 1
                        if shown[k] <= 12:
                            print("differs", n, k, hex(q), x[q & ~7:(q & ~7) + 8].hex(), y[q & ~7:(q & ~7) + 8].hex())
    print(total)
    for kernel in ("kernel.release.vmapple",):
        names = chosen(have)
        print(kernel, len(names), "drivers")
        b = join(v, kernel, names, have)
        print("size", len(b), {n: hex(x[1]) for n, x in segments(b).items()})
