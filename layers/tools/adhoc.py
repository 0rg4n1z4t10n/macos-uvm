#!/usr/bin/env python3
"""adhoc.py FILE...: gives thin 64-bit Mach-O files the kind of signature that Apple's linker makes (ad hoc: hashes only, nobody's name).
macOS loads no unsigned library into a program with a hardened runtime, and the compiler used here signs nothing for Intel."""
import hashlib, os, struct, sys


def sign(path):
    with open(path, "rb") as f:
        data = bytearray(f.read())
    magic, _, _, _, count, size = struct.unpack_from("<6I", data)
    if magic != 0xFEEDFACF:
        raise ValueError(path + ": not a thin 64-bit Mach-O file")
    at, first, link, text = 32, len(data), None, (0, 0)
    for _ in range(count):
        cmd, n = struct.unpack_from("<II", data, at)
        if cmd == 0x1D:
            return False
        if cmd == 0x19:
            name = bytes(data[at + 8:at + 24]).rstrip(b"\0")
            if name == b"__LINKEDIT":
                link = at
            if name == b"__TEXT":
                text = struct.unpack_from("<QQ", data, at + 40)
            for i in range(struct.unpack_from("<I", data, at + 64)[0]):
                offset, kind = struct.unpack_from("<I", data, at + 72 + 80 * i + 48)[0], data[at + 72 + 80 * i + 64]
                if offset and kind not in (1, 12, 18):
                    first = min(first, offset)
        at += n
    if at + 16 > first or link is None:
        raise ValueError(path + ": no room for a signature")
    data += bytes(-len(data) % 16)
    end, name = len(data), os.path.basename(path).encode() + b"\0"
    pages, fixed = (end + 4095) // 4096, 88
    length = fixed + len(name) + 32 * pages
    whole = 20 + length
    struct.pack_into("<4I", data, at, 0x1D, 16, end, whole)
    struct.pack_into("<II", data, 16, count + 1, size + 16)
    offset, = struct.unpack_from("<Q", data, link + 40)
    struct.pack_into("<Q", data, link + 48, end + whole - offset)
    struct.pack_into("<Q", data, link + 32, (end + whole - offset + 16383) // 16384 * 16384)
    directory = struct.pack(">9I4B4I4Q", 0xFADE0C02, length, 0x20400, 0x20002, fixed + len(name), fixed, 0, pages, end, 32, 2, 0, 12,
                            0, 0, 0, 0, 0, text[0], text[1], 0)
    assert len(directory) == fixed
    hashes = b"".join(hashlib.sha256(data[i:min(i + 4096, end)]).digest() for i in range(0, end, 4096))
    data += struct.pack(">5I", 0xFADE0CC0, whole, 1, 0, 20) + directory + name + hashes
    with open(path, "wb") as f:
        f.write(data)
    return True


if __name__ == "__main__":
    for p in sys.argv[1:]:
        sign(p)
