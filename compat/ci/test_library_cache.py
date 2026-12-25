#!/usr/bin/env python3
"""library-cache.py on made-up updates: random bytes in the form of Apple's, signed page by page like a real cache."""
import hashlib, json, lzma, os, random, re, struct, subprocess, sys, tempfile, zipfile

here = os.path.dirname(os.path.abspath(__file__))
rnd = random.Random(7)


def cache(arch, size, uuid, subs=(), symbols=b"\0" * 16, platform=1, named=True, first=0x1d0):
    """SIZE is a multiple of the page's 4096."""
    b = bytearray(rnd.randbytes(size))
    b[:0x300] = bytes(0x300)
    b[:16] = b"dyld_v1" + arch.rjust(8).encode() + b"\0"
    struct.pack_into("<I", b, 0x10, first)
    b[0x58:0x68] = uuid
    struct.pack_into("<I", b, 0xd8, platform)
    struct.pack_into("<2I", b, 0x188, 0x300, len(subs))
    b[0x190:0x1a0] = symbols
    table = b"".join(u + bytes(8) + (n.encode().ljust(32, b"\0") if named else b"") for u, n in subs)
    b[0x300:0x300 + len(table)] = table
    pages = size // 4096
    directory = struct.pack(">9I4BI", 0xfade0c02, 44 + 32 * pages, 0x20001, 0, 44, 0, 0, pages, size, 32, 2, 0, 12, 0)
    blob = struct.pack(">5I", 0xfade0cc0, 20 + len(directory) + 32 * pages, 1, 0, 20) + directory
    struct.pack_into("<2Q", b, 0x28, size, len(blob) + 32 * pages)
    return bytes(b) + blob + b"".join(hashlib.sha256(b[i:i + 4096]).digest() for i in range(0, size, 4096))


def pbzx(b, piece=1 << 18):
    out = b"pbzx" + struct.pack(">Q", piece)
    for i in range(0, len(b), piece):
        part = b[i:i + piece]
        x = lzma.compress(part)
        out += struct.pack(">2Q", len(part), min(len(x), len(part))) + (x if len(x) < len(part) else part)
    return out


def image(contents):
    first, second, third = pbzx(b"places"), pbzx(bytes(16)), pbzx(contents)
    at = 62 + len(first)
    return b"RIDIFF10".ljust(30, b"\0") + struct.pack("<4Q", 62, at, at + len(second), len(third)) + first + second + third


def file(path, b, kind=b"F"):
    h = b"TYP1" + kind + b"PATP" + struct.pack("<H", len(path)) + path.encode() + b"MOD2\xed\1" + (b"DATB" + struct.pack("<I", len(b)) if kind == b"F" else b"")
    return b"AA01" + struct.pack("<H", len(h) + 6) + h + (b if kind == b"F" else b"")


def update(path, files, form=zipfile.ZIP_STORED):
    with zipfile.ZipFile(path, "w", form) as z:
        for n, b in files.items():
            z.writestr(n, b)


def run(zip, arch, out, *more, signer=None):
    tool = here + "/library-cache.py"
    if signer:
        text = open(tool).read()
        tool = out + ".py"
        with open(tool, "w") as f:
            f.write(re.sub(r'SIGNERS = {[^}]*}', 'SIGNERS = {"%s"}' % signer, text))
    return subprocess.run([sys.executable, tool, zip, arch, out, *more], capture_output=True, text=True)


def element(tag, b):
    n = len(b)
    return tag + (bytes([n]) if n < 128 else bytes([128 + (n.bit_length() + 7) // 8]) + n.to_bytes((n.bit_length() + 7) // 8, "big")) + b


def trusted(*caches):
    """A trust cache with the hashes of the caches' signatures."""
    b = b"IM4P" + bytes(9)
    for c in caches:
        offset = struct.unpack_from("<Q", c, 0x28)[0]
        length = struct.unpack_from(">I", c, offset + 24)[0]
        b += hashlib.sha256(c[offset + 20:offset + 20 + length]).digest()[:20] + b"\2\0"
    return b


def signed(folder, list):
    """(manifest, SHA-256 of the certificate): as Apple's for Intel Macs."""
    body = element(b"\x31", element(b"\xff\x84\xea\x85\x9c\x42", b"MANB" + hashlib.sha384(list).digest()))
    if not os.path.exists(folder + "/key"):
        subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:4096", "-nodes", "-keyout", folder + "/key", "-out", folder + "/crt", "-outform", "DER", "-subj", "/CN=test"], check=True, capture_output=True)
    mark = subprocess.run(["openssl", "dgst", "-sha384", "-sign", folder + "/key"], input=body, capture_output=True, check=True).stdout
    certificate = open(folder + "/crt", "rb").read()
    return element(b"\x30", element(b"\x16", b"IM4M") + element(b"\2", b"\0") + body + element(b"\4", mark) + element(b"\x30", certificate)), hashlib.sha256(certificate).hexdigest()


def check(what, right, r=None):
    print("%s: %s" % ("PASS" if right else "FAIL", what))
    if not right:
        sys.exit((r.stdout + r.stderr) if r else 1)


with tempfile.TemporaryDirectory() as d:
    ids = [bytes([n]) * 16 for n in range(1, 9)]
    for arch, other in (("arm64e", "x86_64h"), ("x86_64h", "x86_64")):
        parts = {"": cache(arch, 4096 * 300, ids[0], [(ids[1], ".01"), (ids[2], ".02")], ids[3]), ".01": cache(arch, 4096 * 70, ids[1]), ".02": cache(arch, 4096 * 90, ids[2]), ".symbols": cache(arch, 4096 * 5, ids[3])}
        driver = cache(arch, 4096 * 40, ids[4], [(ids[5], ".01")], platform=19) + cache(arch, 4096 * 3, ids[5], platform=19)
        others = cache(other, 4096 * 50, ids[6], [(ids[7], ".01")]) + cache(other, 4096 * 9, ids[7])
        noise = b"dyld_v1 " + rnd.randbytes(100001)
        contents = driver + noise + parts[""] + others + noise + parts[".01"] + parts[".02"] + parts[".symbols"] + rnd.randbytes(9 << 20)
        name = "AssetData/payloadv2/image_patches/cryptex-system-" + ("arm64e" if arch == "arm64e" else "x86_64")
        list = trusted(*parts.values())
        manifest, signer = signed(d, list)
        firmware = {"AssetData/boot/Firmware/a.trustcache": trusted(driver), "AssetData/boot/Firmware/b.trustcache": list}
        if arch == "x86_64h":
            firmware["AssetData/boot/Firmware/Manifests/Boot/Firmware/b.trustcache.x86legacyap.im4m"] = manifest
        update(d + "/13.zip", {**firmware, "AssetData/payloadv2/payload.000": pbzx(file("bin", b"", b"D")), name: image(contents), "last": rnd.randbytes(30 << 20)})
        out = d + "/13-" + arch
        r = run(d + "/13.zip", arch, out, signer=signer)
        same = r.returncode == 0 and sorted(os.listdir(out)) == sorted(["cache.json"] + ["dyld_shared_cache_" + arch + n for n in parts])
        check("%s out of an image of 13, among DriverKit's and %s's" % (arch, other), same and all(open(out + "/dyld_shared_cache_" + arch + n, "rb").read() == b for n, b in parts.items()), r)
        said = json.load(open(out + "/cache.json"))["parts"]
        check("its sizes and hashes", all(said["dyld_shared_cache_" + arch + n]["sha256"] == hashlib.sha256(b).hexdigest() for n, b in parts.items()) and len({p["cdhash"] for p in said.values()}) == 4)
        check("it says who vouches for them", ("in the trust cache that Apple signed" if arch == "x86_64h" else "in the update's trust cache, which has no signature") in r.stdout, r)
        check("no more is read than needed", "from 0.0%d GB" % 1 in r.stdout or "from 0.00 GB" in r.stdout, r)

    r = run(d + "/13.zip", "x86_64h", d + "/other")
    check("a signature of somebody else's is refused", r.returncode and "signed by somebody else" in r.stderr, r)
    update(d + "/list.zip", {**firmware, "AssetData/boot/Firmware/b.trustcache": list + b"1", name: image(contents)})
    r = run(d + "/list.zip", "x86_64h", d + "/list", signer=signer)
    check("so is a list that isn't the signed one", r.returncode and "isn't the one that Apple signed" in r.stderr, r)
    bent = bytearray(manifest)
    bent[60] ^= 1
    update(d + "/bent.zip", {**firmware, "AssetData/boot/Firmware/Manifests/Boot/Firmware/b.trustcache.x86legacyap.im4m": bytes(bent), name: image(contents)})
    r = run(d + "/bent.zip", "x86_64h", d + "/bent", signer=signer)
    check("and a manifest that was changed", r.returncode and "the signature doesn't fit" in r.stderr, r)
    update(d + "/none.zip", {"AssetData/boot/Firmware/a.trustcache": trusted(driver), name: image(contents)})
    r = run(d + "/none.zip", "x86_64h", d + "/none")
    check("and parts that no list has", r.returncode and "aren't in the update's trust caches" in r.stderr, r)

    changed = bytearray(parts[".02"])
    changed[5000] ^= 1
    update(d + "/bad.zip", {name: image(parts[""] + parts[".01"] + bytes(changed) + parts[".symbols"])})
    r = run(d + "/bad.zip", "x86_64h", d + "/bad")
    check("a changed page is found", r.returncode and "page 1 isn't the one that was signed" in r.stderr, r)
    check("and not looked for with --no-check", run(d + "/bad.zip", "x86_64h", d + "/bad2", "--no-check").returncode == 0)
    update(d + "/part.zip", {name: image(parts[""] + parts[".01"] + parts[".symbols"])})
    r = run(d + "/part.zip", "x86_64h", d + "/part")
    check("a missing part is said", r.returncode and "isn't whole" in r.stderr, r)

    one, two = cache("arm64e", 4096 * 200, ids[0], [(ids[1], "")], named=False, first=0x1c0), cache("arm64e", 4096 * 60, ids[1])
    update(d + "/12.zip", {"AssetData/boot/Firmware/s.trustcache": trusted(one, two), **{"AssetData/payloadv2/payload.%03d" % n: pbzx(b) for n, b in enumerate((file("bin", b"", b"D") + file("bin/ls", rnd.randbytes(5000)),
           file("System/Library/dyld/dyld_shared_cache_arm64e", one), file("System/Library/dyld/dyld_shared_cache_arm64e.1", two), file("System/Library/dyld/aot_shared_cache.0", rnd.randbytes(9999)),
           file("System/Library/dyld/dyld_shared_cache_x86_64h", others)))}})
    r = run(d + "/12.zip", "arm64e", d + "/12")
    check("12's, which has a payload for each file", r.returncode == 0 and open(d + "/12/dyld_shared_cache_arm64e.1", "rb").read() == two and open(d + "/12/dyld_shared_cache_arm64e", "rb").read() == one, r)
    update(d + "/11.zip", {"AssetData/boot/Firmware/s.trustcache": trusted(two), **{"AssetData/payloadv2/payload.%03d" % n: pbzx(b) for n, b in enumerate((file("bin", b"", b"D"), file("System/Library/a", rnd.randbytes(5000)) + file("System/Library/dyld", b"", b"D") +
           file("System/Library/dyld/dyld_shared_cache_arm64e", two) + file("System/Library/dyld/dyld_shared_cache_x86_64h", others) + file("System/z", b"1")))}}, zipfile.ZIP_DEFLATED)
    r = run(d + "/11.zip", "arm64e", d + "/11")
    check("11's, among other files, in a zip that packs them once more", r.returncode == 0 and open(d + "/11/dyld_shared_cache_arm64e", "rb").read() == two, r)
