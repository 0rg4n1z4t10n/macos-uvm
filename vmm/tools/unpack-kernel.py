#!/usr/bin/env python3
"""The kernel of macOS 10.7 to 10.15 as the direct boot takes it: one x86_64 program, unpacked.

unpack-kernel.py IN OUT

IN is Startup/kernelcache (up to 10.10) or PrelinkedKernels/prelinkedkernel (10.11 on): perhaps for two
processors, and packed with LZSS or LZVN behind a header of 0x180 bytes. OUT is as large as the memory it
fills, 30 to 95 MB, and made once for each base disk.
"""
import struct, subprocess, sys, tempfile, zlib

HEADER = 0x180
X86_64 = 0x01000007
COMPRESSION_LZFSE = 0x801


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
    """As one block of an LZFSE stream, which Apple's own library reads; lzfse is the same code elsewhere."""
    stream = b"bvxn" + struct.pack("<2I", size, len(data)) + data + b"bvx$"
    if sys.platform == "darwin":
        import ctypes
        decode = ctypes.CDLL("/usr/lib/libcompression.dylib").compression_decode_buffer
        decode.argtypes = [ctypes.c_char_p, ctypes.c_size_t, ctypes.c_char_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_int]
        decode.restype = ctypes.c_size_t
        out = ctypes.create_string_buffer(size)
        return out.raw[:decode(out, size, stream, len(stream), None, COMPRESSION_LZFSE)]
    with tempfile.NamedTemporaryFile() as f:
        f.write(stream)
        f.flush()
        return subprocess.run(["lzfse", "-decode", "-i", f.name], stdout=subprocess.PIPE, check=True).stdout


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
