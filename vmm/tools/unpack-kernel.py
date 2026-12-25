#!/usr/bin/env python3
"""The kernel of macOS 10.7 to 10.15 as the direct boot takes it: one x86_64 program, unpacked.

unpack-kernel.py IN OUT

IN is Startup/kernelcache (up to 10.10) or PrelinkedKernels/prelinkedkernel (10.11 on): perhaps for two
processors, and packed with LZSS or LZVN behind a header of 0x180 bytes. OUT is as large as the memory it
fills, 30 to 95 MB, and made once for each base disk. LZVN is unpacked here, as the one in macOS 26's libcompression
gave other bytes for 10.14.6's kernel than the open source lzfse does.
"""
import struct, sys, zlib

HEADER = 0x180
X86_64 = 0x01000007


def lzss(data, size):
    window, at = bytearray(b" " * 4096), 4096 - 18
    out, i, flags = bytearray(), 0, 0
    while len(out) < size and i < len(data):
        flags >>= 1
        if not flags & 0x100:
            flags = data[i] | 0xFF00
            i += 1
        if flags & 1:
            piece = data[i:i + 1]
            i += 1
        else:
            start, length = data[i] | (data[i + 1] & 0xF0) << 4, (data[i + 1] & 15) + 3
            i += 2
            piece = bytearray()
            for k in range(length):
                byte = window[(start + k) & 4095]
                window[(at + k) & 4095] = byte
                piece.append(byte)
        for k, byte in enumerate(piece):
            window[(at + k) & 4095] = byte
        at = (at + len(piece)) & 4095
        out += piece
    return bytes(out)


def lzvn(data, size):
    out, i, distance = bytearray(), 0, 0
    while len(out) < size:
        op = data[i]
        low = op & 7
        if op >= 0xE0:
            count, i = (op & 15, i + 1) if op & 15 else (data[i + 1] + 16, i + 2)
            literal, match = (0, count) if op & 0x10 else (count, 0)
        elif 0xA0 <= op < 0xC0:
            more = data[i + 1] | data[i + 2] << 8
            literal, match, distance, i = op >> 3 & 3, (low << 2 | more & 3) + 3, more >> 2, i + 3
        elif 0x70 <= op < 0x80 or 0xD0 <= op or low == 6 and op < 0x40:
            if op == 6:
                break
            if op not in (14, 22):
                raise ValueError("unknown LZVN code %#x" % op)
            i += 1
            continue
        else:
            literal, match = op >> 6, (op >> 3 & 7) + 3
            if low == 7:
                distance, i = data[i + 1] | data[i + 2] << 8, i + 3
            elif low == 6:
                i += 1
            else:
                distance, i = low << 8 | data[i + 1], i + 2
        if literal:
            out += data[i:i + literal]
            i += literal
        if match:
            start = len(out) - distance
            if start < 0 or not distance:
                raise ValueError("LZVN distance %d at %d" % (distance, len(out)))
            if distance >= match:
                out += out[start:start + match]
            else:
                out += (out[start:] * (match // distance + 1))[:match]
    return bytes(out)


def unpack(data):
    if data[:4] == b"\xca\xfe\xba\xbe":
        for k in range(struct.unpack_from(">I", data, 4)[0]):
            cpu, _, offset, length, _ = struct.unpack_from(">5I", data, 8 + 20 * k)
            if cpu == X86_64:
                data = data[offset:offset + length]
                break
        else:
            sys.exit("no kernel for x86_64 in it")
    if data[:4] == b"comp":
        kind = data[4:8]
        adler, size, packed = struct.unpack_from(">3I", data, 8)
        if kind not in (b"lzss", b"lzvn") or packed > len(data) - HEADER:
            sys.exit("packed in an unknown way: %r" % kind)
        data = {b"lzss": lzss, b"lzvn": lzvn}[kind](data[HEADER:HEADER + packed], size)
        if len(data) != size or zlib.adler32(data) != adler:
            sys.exit("unpacked to %d bytes of %d, or with a wrong checksum" % (len(data), size))
    if len(data) < 32 or struct.unpack_from("<2I", data) != (0xFEEDFACF, X86_64) or struct.unpack_from("<I", data, 12)[0] not in (2, 12):
        sys.exit("not an x86_64 kernel")
    return data


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    with open(sys.argv[1], "rb") as f:
        kernel = unpack(f.read())
    with open(sys.argv[2], "wb") as f:
        f.write(kernel)
