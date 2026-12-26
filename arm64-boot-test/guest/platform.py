#!/usr/bin/env python3
"""platform.py FILE NUMBER: marks a program for one architecture as made for another of Apple's platforms (2 is iOS, 6 is Catalyst). Before it's signed."""
import struct
import sys

path, platform = sys.argv[1], int(sys.argv[2])
code = bytearray(open(path, 'rb').read())
at, found = 32, 0
for _ in range(struct.unpack_from('<I', code, 16)[0]):
    command, size = struct.unpack_from('<II', code, at)
    if command == 0x32:  # LC_BUILD_VERSION: platform, oldest system, SDK
        struct.pack_into('<III', code, at + 8, platform, 17 << 16, 18 << 16)
        found += 1
    at += size
if found != 1:
    sys.exit(f'{path}: {found} build versions')
open(path, 'wb').write(code)
