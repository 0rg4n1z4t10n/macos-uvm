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
