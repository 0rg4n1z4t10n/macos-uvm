#!/usr/bin/env python3
"""whole-macos.py on a made-up update in the form of Apple's: files, folders, links, extended attributes in front of the contents, several payloads, the library cache in its image."""
import importlib.util, json, os, stat, struct, subprocess, sys, tempfile

here = os.path.dirname(os.path.abspath(__file__))
sys.argv = [sys.argv[0]]
text = open(os.path.join(here, "..", "ci", "test_library_cache.py")).read()
made = {"__file__": os.path.join(here, "..", "ci", "test_library_cache.py")}
exec(compile(text[:text.index("\ndef run(")], "test_library_cache.py", "exec"), made)


def entry(kind, path, contents=b"", mode=0o755, attributes=b"", target="", when=1_600_000_000):
    def text(key, s):
        return key + b"P" + struct.pack("<H", len(s.encode())) + s.encode()
    h = b"TYP1" + kind + text(b"PAT", path) + (text(b"LNK", target) if kind == b"L" else b"")
    h += b"UID1\0GID1\0MOD2" + struct.pack("<H", mode) + b"FLG4" + struct.pack("<I", 0x80000) + b"MTMT" + struct.pack("<QI", when, 5)
    h += (b"XATA" + struct.pack("<H", len(attributes)) if attributes else b"") + (b"DATB" + struct.pack("<I", len(contents)) if kind == b"F" else b"")
    return b"AA01" + struct.pack("<H", len(h) + 6) + h + attributes + contents


big = made["rnd"].randbytes(3 << 20)
one = b"".join([entry(b"D", ""), entry(b"D", "bin"), entry(b"F", "bin/sh", b"shell", 0o4755), entry(b"F", "bin/empty"), entry(b"L", "bin/link", target="../usr/sh"), entry(b"D", "System"),
                entry(b"F", "System/big", big, 0o644, attributes=b"attributes" * 9)])
two = b"".join([entry(b"D", "System/Applications/A.app", when=7), entry(b"F", "System/Applications/A.app/ä", b"x", 0o600),
                entry(b"F", "System/Library/dyld/dyld_shared_cache_arm64e", b"not for Intel")])
only = entry(b"F", "System/Library/dyld/aot_shared_cache", big)
uuid = bytes(range(16))
library = made["cache"]("x86_64h", 1 << 20, uuid, [(uuid[::-1], ".01")])
part = made["cache"]("x86_64h", 1 << 18, uuid[::-1], first=0x1d0)
failed = 0


def check(what, right, r=None):
    global failed
    failed += not right
    print("%s %s%s" % ("ok  " if right else "FAIL", what, "" if right or r is None else "\n" + r.stdout[-600:] + r.stderr[-1500:]))


with tempfile.TemporaryDirectory() as d:
    def go(name, payloads, *more):
        files = {"AssetData/payloadv2/payload.%03d" % n: made["pbzx"](b) for n, b in enumerate(payloads)}
        files["AssetData/payloadv2/image_patches/cryptex-system-x86_64"] = made["image"](b"other files" + library + bytes(99) + part + b"more")
        made["update"](d + "/" + name + ".zip", files)
        return subprocess.run([sys.executable, here + "/whole-macos.py", d + "/" + name + ".zip", d + "/" + name, *more], capture_output=True, text=True)
    r = go("all", [one, two, only])
    root = d + "/all/"
    check("runs", r.returncode == 0, r)
    have = {os.path.relpath(os.path.join(p, f), root) for p, _, fs in os.walk(root) for f in fs}
    lib = "System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_x86_64h"
    check("every file and no cache for others", have == {"bin/sh", "bin/empty", "bin/link", "System/big", "System/Applications/A.app/ä", lib, lib + ".01"}, r)
    check("contents behind extended attributes", open(root + "System/big", "rb").read() == big)
    check("the library cache", open(root + lib, "rb").read() == library and open(root + lib + ".01", "rb").read() == part)
    s = os.stat(root + "bin/sh")
    check("modes, owners and flags in the list", "4755\t0\t0\t80000\tbin/sh\n" in open(d + "/all.facts").read())
    check("times, and nothing here with another user's rights", stat.S_IMODE(s.st_mode) == 0o755 and s.st_mtime_ns == 1_600_000_000 * 10**9 + 5 and os.stat(root + "bin/empty").st_size == 0)
    check("a folder's time after its files", os.stat(root + "System/Applications/A.app").st_mtime_ns == 7 * 10**9 + 5)
    check("links", os.readlink(root + "bin/link") == "../usr/sh")
    check("one hash of everything, the same again", r.stdout.split()[-2:][0] == "sha256" and go("again", [two, only, one]).stdout.split()[-1] == r.stdout.split()[-1], r)
    sums = {go("one" + mode, [entry(b"F", "bin/x", b"1", int(mode, 8)), two]).stdout.split()[-1] for mode in ("755", "4755")}
    check("another one for another mode", len(sums) == 2)
    check("--sum keeps nothing", go("sum", [one, two, only], "--sum").stdout.split()[-1] == r.stdout.split()[-1] and not os.path.exists(d + "/sum"))
    check("the list", json.load(open(d + "/all.json"))["files"]["bin/sh"][0] == "F")
    r = go("small", [one, two, only], "--small")
    check("small", r.returncode == 0 and not os.path.exists(d + "/small/System/big") and os.path.exists(d + "/small/bin/sh"), r)
    for name, bad in (("out", entry(b"F", "../x", b"y")), ("abs", entry(b"F", "/tmp/x", b"y")), ("twice", entry(b"F", "a", b"1") + entry(b"F", "a", b"2")), ("cut", one[:-9])):
        r = go(name, [bad])
        check("refused: " + name, r.returncode != 0 and not os.path.exists(d + "/x"), r)
sys.exit(1 if failed else 0)
