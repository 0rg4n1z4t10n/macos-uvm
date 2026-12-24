#!/usr/bin/env python3
"""Sign a dyld shared cache file again, ad hoc, with hashes of 20 bytes in place of 32.

The kernel reads the signature of the whole cache (32 bytes for each 4 KB, 7 MB for Intel's) and
copies it before the first program starts. SHA-256 cut to 20 bytes is a hash type XNU knows, and
makes that 4 MB. The file must be stored uncompressed (unpack.py).

resign.py [-n] FILE...     -n: only say what the signature is
Env: CACHE_HASHES=code hashes only the part up to the end of the code, see hostbase/hostfs.c.
"""
import hashlib, os, struct, sys

SUPER, CODEDIR, REQS, CMS = 0xFADE0CC0, 0xFADE0C02, 0xFADE0C01, 0xFADE0B01
PAGE, KEEP, SHA256_TRUNCATED, ADHOC = 4096, 20, 3, 2


def blobs(data):
    magic, _, count = struct.unpack_from(">3I", data)
    if magic != SUPER:
        sys.exit("no signature where the header says")
    for i in range(count):
        slot, at = struct.unpack_from(">2I", data, 12 + 8 * i)
        kind, size = struct.unpack_from(">2I", data, at)
        yield slot, kind, data[at:at + size]


def describe(cd):
    f = struct.unpack_from(">9I4B", cd)
    end = cd.index(b"\0", f[5])
    return {"length": f[1], "version": hex(f[2]), "flags": hex(f[3]), "identifier": cd[f[5]:end].decode(), "special": f[6],
            "pages": f[7], "limit": f[8], "hash size": f[9], "hash type": f[10], "platform": f[11], "page shift": f[12]}


def code_pages(header, pages):
    at, count = struct.unpack_from("<2I", header, 0x10)
    if os.environ.get("CACHE_HASHES") != "code" or count > (PAGE - 0x100) // 32 or at > PAGE - 32 * count:
        return pages
    maps = [struct.unpack_from("<3Q2I", header, at + 32 * i) for i in range(count)]
    end = max([size + offset for _, size, offset, _, prot in maps if prot & 4], default=0)
    return pages if end == 0 or end // PAGE + 1 >= pages else end // PAGE


def codedir(identifier, hashes, limit, covered):
    name = identifier.encode() + b"\0"
    specials = 2
    reqs = struct.pack(">3I", REQS, 12, 0)
    slots = hashlib.sha256(reqs).digest()[:KEEP] + bytes(KEEP)
    names = 88
    scatter = struct.pack(">2I", covered, 0).ljust(48, b"\0") if covered else b""
    first = names + len(name) + len(scatter) + len(slots)
    head = struct.pack(">9I4B", CODEDIR, first + len(hashes), 0x20400, ADHOC, first, names, specials, len(hashes) // KEEP, limit,
                       KEEP, SHA256_TRUNCATED, 0, PAGE.bit_length() - 1)
    head += struct.pack(">4IQ3Q", 0, names + len(name) if scatter else 0, 0, 0, 0, 0, 0, 0)
    assert len(head) == names
    return head + name + scatter + slots + hashes, reqs


def main(path, look):
    with open(path, "rb" if look else "r+b") as f:
        header = f.read(PAGE)
        if not header.startswith(b"dyld_v1"):
            sys.exit("%s: not a dyld cache" % path)
        at, size = struct.unpack_from("<2Q", header, 0x28)
        f.seek(at)
        old = [describe(b) for _, kind, b in blobs(f.read(size)) if kind == CODEDIR]
        print("%s: signature of %d bytes at %d of %d, %s" % (path, size, at, os.fstat(f.fileno()).st_size, old))
        if look:
            return
        assert at % PAGE == 0 and at < 1 << 32

        def build(page0):
            cd, reqs = codedir(old[0]["identifier"], hashlib.sha256(page0).digest()[:KEEP] + rest, at, covered if covered < at // PAGE else 0)
            parts = [(0, cd), (2, reqs), (0x10000, struct.pack(">2I", CMS, 8))]
            where, table, body = 12 + 8 * len(parts), b"", b""
            for slot, blob in parts:
                table += struct.pack(">2I", slot, where + len(body))
                body += blob
            return struct.pack(">3I", SUPER, where + len(body), len(parts)) + table + body

        covered = code_pages(header, at // PAGE)
        f.seek(PAGE)
        rest = b"".join(hashlib.sha256(f.read(PAGE)).digest()[:KEEP] for _ in range(min(covered + 1, at // PAGE) - 1))
        new = -(-len(build(header)) // PAGE) * PAGE
        header = header[:0x30] + struct.pack("<Q", new) + header[0x38:]
        f.seek(0)
        f.write(header)
        f.seek(at)
        f.write(build(header).ljust(new, b"\0"))
        f.truncate()
        print("%s: now %d bytes" % (path, new))


look = sys.argv[1:2] == ["-n"]
for p in sys.argv[1 + look:]:
    main(p, look)
