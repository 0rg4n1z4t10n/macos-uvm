#!/usr/bin/env python3
"""Store the often read parts of a compressed file unpacked, and leave the rest compressed:
hotraw.py FILE HOTLIST. Needs root.

macOS compresses a file (decmpfs) in chunks of 64 KB, and a chunk may also be stored as it is.
HOTLIST has one "OFFSET LENGTH" in KB per line (vmm/guest/resident.c -l). The file keeps its
content, size, owner and mode."""
import ctypes, hashlib, os, stat, struct, sys

CHUNK = 65536
READ = 16 << 20
SHOW = 0x20  # XATTR_SHOWCOMPRESSION
RAW = {8: 0x06, 12: 0xff}  # lzvn, lzfse
libc = ctypes.CDLL(None, use_errno=True)
libc.getxattr.restype = ctypes.c_ssize_t


def check(r, what):
    if r < 0:
        e = ctypes.get_errno()
        raise OSError(e, "%s: %s" % (what, os.strerror(e)))
    return r


def getx(path, name, pos=0, size=None):
    p, n = path.encode(), name.encode()
    if size is None:
        size = check(libc.getxattr(p, n, None, ctypes.c_size_t(0), 0, SHOW), name)
    b = ctypes.create_string_buffer(size)
    got = check(libc.getxattr(p, n, b, ctypes.c_size_t(size), ctypes.c_uint32(pos), SHOW), name)
    return b.raw[:got]


def setx(path, name, data):
    check(libc.setxattr(path.encode(), name.encode(), data, ctypes.c_size_t(len(data)), 0, SHOW), name)


def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        while True:
            b = f.read(READ)
            if not b:
                return h.digest()
            h.update(b)


def main(path, hotlist):
    head = getx(path, "com.apple.decmpfs")
    magic, kind, size = struct.unpack_from("<IIQ", head)
    if magic != 0x636d7066 or kind not in RAW:
        sys.exit("%s: compression type %d is not supported" % (path, kind))
    rsrc_size = check(libc.getxattr(path.encode(), b"com.apple.ResourceFork", None, ctypes.c_size_t(0), 0, SHOW), "size")
    chunks = -(-size // CHUNK)
    n = struct.unpack("<I", getx(path, "com.apple.ResourceFork", 0, 4))[0] // 4 - 1
    t = struct.unpack("<%dI" % (n + 1), getx(path, "com.apple.ResourceFork", 0, 4 * (n + 1)))
    places = [(t[i], t[i + 1] - t[i]) for i in range(n)]
    if n != chunks:
        sys.exit("%s: %d chunks where %d were expected" % (path, n, chunks))
    hot = set()
    with open(hotlist) as f:
        for line in f:
            if line.strip() and not line.startswith("#"):
                a, b = (int(x) * 1024 for x in line.split())
                hot.update(range(a // CHUNK, min(chunks, -(-(a + b) // CHUNK))))

    # All of it goes through memory, because Apple's image has no room for a second copy.
    before = digest(path)
    fork = b"".join(getx(path, "com.apple.ResourceFork", at, min(READ, rsrc_size - at)) for at in range(0, rsrc_size, READ))
    out, table, already = [], [4 * (n + 1)], 0
    with open(path, "rb") as plain:
        for i, (at, length) in enumerate(places):
            block = fork[at:at + length]
            if i in hot:
                plain.seek(i * CHUNK)
                block = bytes([RAW[kind]]) + plain.read(CHUNK)
                already += len(block) == length
            out.append(block)
            table.append(table[-1] + len(block))
    st = os.stat(path)
    os.unlink(path)
    with open(path, "wb"):
        pass
    with open(path + "/..namedfork/rsrc", "wb") as f:
        f.write(struct.pack("<%dI" % (n + 1), *table))
        for block in out:
            f.write(block)
    setx(path, "com.apple.decmpfs", head)
    os.chflags(path, stat.UF_COMPRESSED)
    os.chown(path, st.st_uid, st.st_gid)
    os.chmod(path, stat.S_IMODE(st.st_mode))
    if digest(path) != before:
        sys.exit("%s: the new file reads differently" % path)
    os.utime(path, ns=(st.st_atime_ns, st.st_mtime_ns))
    print("%s: type %d, %d of %d chunks as they are (%d were), %.1f MB in place of %.1f MB"
          % (os.path.basename(path), kind, len(hot), n, already, table[-1] / 1e6, rsrc_size / 1e6))


main(*sys.argv[1:])
