#!/usr/bin/env python3
"""base-from-zip.py ZIP [OUT]: the recovery system for Intel in the update that an installer carries (com_apple_MobileAsset_MacSoftwareUpdate/*.zip).
Without OUT it only says which file that is.

Up to 12 or so it is AssetData/Restore/BaseSystem.dmg. Later ones have it as basesystem_patches/x86_64BaseSystem.dmg: a "BXDIFF50" patch to
nothing, which is 60 bytes (magic, 8 unknown, size of the result, size of the control part, here 0, size of the rest, SHA-1 of the
result) and then the whole result in pbzx: "pbzx", 8 bytes, and for each piece its size, its packed size, both big-endian, and an xz stream.
Either way the result has to match the chunk list beside it, AssetData/Restore/BaseSystem.chunklist."""
import collections, concurrent.futures, hashlib, lzma, os, struct, sys, zipfile

z = zipfile.ZipFile(sys.argv[1])
names = {i.filename: i.file_size for i in z.infolist()}
plain, patch, chunks = "AssetData/Restore/BaseSystem.dmg", "AssetData/payloadv2/basesystem_patches/x86_64BaseSystem.dmg", "AssetData/Restore/BaseSystem.chunklist"
name = next((n for n in (plain, patch) if n in names), None)
if not name:
    print("\n".join("%14d %s" % (s, n) for n, s in names.items() if ".dmg" in n or n.endswith(".chunklist")))
    sys.exit("no recovery system in this zip")
print("recovery system: %s, %d bytes" % (name, names[name]))
if len(sys.argv) < 3:
    sys.exit()


def need(f, n):
    b = f.read(n)
    if len(b) != n:
        sys.exit("%s ends too early" % name)
    return b


def whole(f):
    while True:
        b = f.read(4 << 20)
        if not b:
            return
        yield b


def patched(f):
    magic, _, size, control, rest, sha1 = struct.unpack("<8s4Q20s", need(f, 60))
    if magic != b"BXDIFF50" or control or rest != names[name] - 60 or need(f, 4) != b"pbzx":
        sys.exit("a patch of another kind: %r, control %d" % (magic, control))
    need(f, 8)
    seen, count, left = hashlib.sha1(), 0, rest - 12

    def unpack(b, n):
        b = lzma.decompress(b) if b[:6] == b"\xfd7zXZ\0" else b
        if len(b) != n:
            sys.exit("a piece has another size")
        return b
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        waiting = collections.deque()
        while left or waiting:
            while left and len(waiting) < 32:
                n, packed = struct.unpack(">2Q", need(f, 16))
                waiting.append(pool.submit(unpack, need(f, packed), n))
                left -= 16 + packed
            b = waiting.popleft().result()
            seen.update(b)
            count += len(b)
            yield b
    if count != size or seen.digest() != sha1:
        sys.exit("the recovery system has another size or checksum than the patch says")


with z.open(name) as f, open(sys.argv[2], "wb") as out:
    for b in (whole if name == plain else patched)(f):
        out.write(b)
c = z.read(chunks)
count, at = struct.unpack_from("<2Q", c, 12)
with open(sys.argv[2], "rb") as f:
    for i in range(count):
        size, digest = struct.unpack_from("<I32s", c, at + 36 * i)
        if hashlib.sha256(f.read(size)).digest() != digest:
            sys.exit("the recovery system doesn't match its chunk list")
    if f.read(1):
        sys.exit("the recovery system is longer than its chunk list")
print("written, %d chunks match" % count)
