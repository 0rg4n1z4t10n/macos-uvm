#!/usr/bin/env python3
"""platform.py FILE NUMBER: marks a program for one architecture as made for another of Apple's platforms (2 is iOS, 6 is Catalyst). Before it's signed.
platform.py FILE arm64e: marks an arm64 library as arm64e, the only kind that Apple's own programs load. It has to sign the functions that it hands out itself."""
import struct
import sys

path = sys.argv[1]
code = bytearray(open(path, 'rb').read())
if sys.argv[2] == 'arm64e':
    struct.pack_into('<I', code, 8, 0x80000002)
    open(path, 'wb').write(code)
    sys.exit()
platform = int(sys.argv[2])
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
