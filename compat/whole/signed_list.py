"""Apple's signed list of all files of a macOS (AssetData/boot/Firmware/*.mtree in the whole update): found, its signature checked, unpacked."""
import ctypes, ctypes.util, functools, hashlib, os, re, struct, subprocess, sys, tempfile


@functools.lru_cache(None)
def lzfse():
    """decode(bytes, size), by macOS's own library or the lzfse program."""
    if sys.platform == "darwin":
        f = ctypes.CDLL("/usr/lib/libcompression.dylib").compression_decode_buffer
        f.restype, f.argtypes = ctypes.c_size_t, [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_int]

        def decode(b, n):
            out = ctypes.create_string_buffer(n + 1)
            return out.raw[:f(out, n + 1, b, len(b), None, 0x801)]
        return decode

    def decode(b, n):
        with tempfile.NamedTemporaryFile() as f:
            f.write(b)
            f.flush()
            return subprocess.run(["lzfse", "-decode", "-i", f.name], check=True, capture_output=True).stdout
    return decode


def pieces(b):
    """The pieces of a pbze stream, unpacked."""
    if b[:4] != b"pbze":
        raise ValueError("the list is packed in another way: %r" % b[:4])
    at = 12
    while at < len(b):
        n, packed = struct.unpack_from(">2Q", b, at)
        piece = b[at + 16:at + 16 + packed]
        at += 16 + packed
        out = piece if n == packed else lzfse()(piece, n)
        if len(out) != n:
            raise ValueError("a piece of the list has another size")
        yield out


def entries(whole, b):
    """The files in the list's archive: digest.db, with the hashes, and mtree.txt, with the names."""
    at, found = 0, {}
    while at < len(b):
        size = int.from_bytes(b[at + 4:at + 6], "little")
        h, blobs = whole.header(b[at + 6:at + size])
        at += size
        n = sum(s for _, s in blobs)
        found[h.get("PAT")] = b[at:at + n]
        at += n
    return found


PIECE = 4 * 4096


def hashes(db):
    """Every SHA-256 in digest.db. A record is 10 00 00 00 24 00 00 00, then in 16 bytes which file and where in it, then in 36 a zero, how many blocks of
    4096 bytes, the hash's size and the hash: of 16 KB of the file at most, filled up with zeros to the end of its last block. Found by looking for the
    records' beginnings, since Apple hasn't described the form."""
    found, at, mark = set(), 0, struct.pack("<2I", 16, 36)
    while (at := db.find(mark, at)) >= 0:
        value = db[at + 24:at + 60]
        if value[3:4] == b"\x20":
            found.add(value[4:])
        at += 8
    return found


def signed_list(cache, z, remote):
    """(name in the update, contents) of the list for Intel Macs, after a look at Apple's signature on it."""
    names, seen = z.namelist(), []
    for name in sorted(n for n in names if re.search(r"^AssetData/boot/Firmware/[^/]*\.mtree$|/OS\.dmg\.mtree$", n)):
        folder, file = name.rsplit("/", 1)
        manifests = [n for n in names if re.search(r"/Manifests/Boot/.*%s\.x86legacyap\.im4m$" % re.escape(file), n)]
        if not manifests:
            continue
        b = b"".join(cache.contents(z, remote, name))
        if not any(hashlib.sha384(b).digest() in cache.by_apple(z.read(m)) for m in manifests):
            seen.append(name)
            continue
        _, at, end = cache.der(b)
        payload = cache.inside(b, at, end)[3]
        _, at, end = cache.der(payload)
        return name, b"".join(pieces(payload[at:end]))
    raise ValueError("no list of files with Apple's signature for Intel Macs%s" % (": %s isn't the one that was signed" % ", ".join(seen) if seen else ""))
