#!/usr/bin/env python3
"""The parts of library cache files: cachemap.py FILE...  Offsets and sizes in MB."""
import struct, sys

for path in sys.argv[1:]:
    with open(path, "rb") as f:
        head = f.read(1 << 16)
    at, count = struct.unpack_from("<2I", head, 0x10)
    sign, length = struct.unpack_from("<2Q", head, 0x28)
    print("%s: signature at %.1f, %.2f" % (path.rsplit("/", 1)[1], sign / 1048576, length / 1048576))
    for i in range(count):
        address, size, offset, most, first = struct.unpack_from("<3Q2I", head, at + 32 * i)
        print("  %#x offset %.1f size %.1f %s" % (address, offset / 1048576, size / 1048576, "".join(c if first & b else "-" for c, b in zip("rwx", (1, 2, 4)))))
