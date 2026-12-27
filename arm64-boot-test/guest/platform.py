#!/usr/bin/env python3
"""platform.py FILE NUMBER: marks a program for one architecture as made for another of Apple's platforms (2 is iOS, 6 is Catalyst). Before it's signed.
platform.py FILE arm64e [LIBRARY]: marks an arm64 library as arm64e, the only kind that Apple's own programs load. It has to sign the functions that it hands out itself.
With LIBRARY, one that it's linked with, all of that one's functions can be found in it too.
Its UUID is made from its contents, because the linker's depends on the folder it was built in, and a changed program has the base disk made anew."""
import hashlib
import struct
import sys


def join_lazy(code, at, size):
    """zig's linker ends the entry of each function with 0, and for arm64e dyld reads all entries as one: the ends in between become "a pointer" (0x51), which each entry is anyway."""
    end, ends = at + size, []
    while at < end:
        what = code[at] & 0xf0
        if not code[at]:
            ends.append(at)
        at += 1
        if what == 0x40:
            at = code.index(0, at) + 1
        elif what in (0x20, 0x60, 0x70, 0x80, 0xa0):
            while code[at] & 0x80:
                at += 1
            at += 1
        elif what not in (0x00, 0x10, 0x30, 0x50, 0x90):
            sys.exit(f'{path}: lazy binding {what:#x}')
    last = max((i for i in range(len(ends)) if i == 0 or ends[i] != ends[i - 1] + 1), default=0)
    for i in ends[:last]:
        code[i] = 0x51


path = sys.argv[1]
code = bytearray(open(path, 'rb').read())
if sys.argv[2] == 'arm64e':
    struct.pack_into('<I', code, 8, 0x80000002)
    at = 32
    for _ in range(struct.unpack_from('<I', code, 16)[0]):
        command, size = struct.unpack_from('<II', code, at)
        if command == 0x80000022:  # LC_DYLD_INFO_ONLY
            join_lazy(code, *struct.unpack_from('<II', code, at + 32))
        if command == 0xc and code[at + 24:at + size].split(b'\0')[0].decode() == ''.join(sys.argv[3:]):  # LC_LOAD_DYLIB
            struct.pack_into('<I', code, at, 0x8000001f)  # LC_REEXPORT_DYLIB
            struct.pack_into('<I', code, 24, struct.unpack_from('<I', code, 24)[0] & ~0x100000)  # MH_NO_REEXPORTED_DYLIBS
        at += size
    at = 32
    for _ in range(struct.unpack_from('<I', code, 16)[0]):
        command, size = struct.unpack_from('<II', code, at)
        if command == 0x1b:  # LC_UUID
            code[at + 8:at + 24] = bytes(16)
            code[at + 8:at + 24] = hashlib.sha256(code).digest()[:16]
        at += size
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
