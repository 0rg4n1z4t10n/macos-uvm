#!/usr/bin/env python3
"""platform.py FILE NUMBER: marks a program for one architecture as made for another of Apple's platforms (2 is iOS, 6 is Catalyst). Before it's signed.
platform.py FILE arm64e [LIBRARY]: marks an arm64 library as arm64e, the only kind that Apple's own programs load. It has to sign the functions that it hands out itself.
With LIBRARY, one that it's linked with, all of that one's functions can be found in it too.
Its UUID is made from its contents, because the linker's depends on the folder it was built in, and a changed program has the base disk made anew."""
import hashlib
import struct
import sys


def number(code, at):
    value = shift = 0
    while True:
        value |= (code[at] & 0x7f) << shift
        shift += 7
        at += 1
        if not code[at - 1] & 0x80:
            return value, at


def as_number(value):
    out = bytearray()
    while value > 0x7f:
        out.append(value & 0x7f | 0x80)
        value >>= 7
    return out + bytes([value])


def rebases(code, at, size):
    """The pointers that the loader moves with the program: (segment, offset)."""
    end, segment, offset, out = at + size, 0, 0, []

    def add(times, skip=0):
        nonlocal offset
        for _ in range(times):
            out.append((segment, offset))
            offset += 8 + skip

    while at < end:
        what, low = code[at] & 0xf0, code[at] & 15
        at += 1
        if what == 0x20:
            segment = low
            offset, at = number(code, at)
        elif what == 0x30:
            more, at = number(code, at)
            offset += more
        elif what == 0x40:
            offset += 8 * low
        elif what == 0x50:
            add(low)
        elif what == 0x60:
            times, at = number(code, at)
            add(times)
        elif what == 0x70:
            skip, at = number(code, at)
            add(1, skip)
        elif what == 0x80:
            times, at = number(code, at)
            skip, at = number(code, at)
            add(times, skip)
        elif what not in (0x00, 0x10):
            sys.exit(f'{path}: rebasing {what:#x}')
    return out


def bindings(code, at, size):
    """The pointers to other libraries: (segment, offset, library, name)."""
    end, segment, offset, library, name, out = at + size, 0, 0, 0, b'', []
    while at < end:
        what, low = code[at] & 0xf0, code[at] & 15
        at += 1
        if what == 0x10:
            library = low
        elif what == 0x40:
            to = code.index(0, at)
            name, at = bytes(code[at:to]), to + 1
        elif what == 0x70:
            segment = low
            offset, at = number(code, at)
        elif what == 0x80:
            more, at = number(code, at)
            offset += more
        elif what == 0x90:
            out.append((segment, offset, library, name))
            offset += 8
        elif what not in (0x00, 0x50):
            sys.exit(f'{path}: binding {what:#x}')
    return out


def chain(code, info, segments):
    """zig's linker lists which pointers the loader has to fill in. In a file of the arm64e kind dyld expects them the way Apple's first arm64e programs had them: each pointer says itself what belongs there
    and how far the next one is, and the list holds the names and where each chain begins. Otherwise macOS 26 and older fill in nothing, and 27 only up to the first end mark of the list."""
    rebase, rebase_size, bind, bind_size, weak, weak_size, lazy, lazy_size = struct.unpack_from('<8I', code, info + 8)
    if weak_size or rebase + rebase_size != bind or lazy_size and bind + bind_size != lazy:
        sys.exit(f"{path}: the linker's lists lie in another way")
    names, pointers = [], {}
    for segment, offset in rebases(code, rebase, rebase_size):
        target, = struct.unpack_from('<Q', code, segments[segment] + offset)
        pointers[segment, offset] = target & (1 << 43) - 1 | target >> 56 << 43
    for segment, offset, library, name in bindings(code, bind, bind_size) + bindings(code, lazy, lazy_size):
        if name == b'dyld_stub_binder':  # for functions bound at their first call, and here none is
            continue
        if (library, name) not in names:
            names.append((library, name))
        pointers[segment, offset] = names.index((library, name)) | 1 << 62
    steps = bytearray([0xd0]) + as_number(len(names))
    for library, name in names:
        steps += bytes([0x10 | library, 0x40]) + name + b'\0\x51\x90'
    places = sorted(pointers)
    for i, (segment, offset) in enumerate(places):
        after = places[i + 1] if i + 1 < len(places) else (None, 0)
        near = after[0] == segment and after[1] >> 12 == offset >> 12
        if not i or places[i - 1][0] != segment or places[i - 1][1] >> 12 != offset >> 12:
            steps += bytes([0x70 | segment]) + as_number(offset) + b'\xd1'
        struct.pack_into('<Q', code, segments[segment] + offset, pointers[segment, offset] | (after[1] - offset >> 3 if near else 0) << 51)
    room = rebase_size + bind_size + lazy_size
    if len(steps) >= room:
        sys.exit(f'{path}: {len(steps)} bytes of bindings, room for {room}')
    code[rebase:rebase + room] = steps + bytes(room - len(steps))
    struct.pack_into('<8I', code, info + 8, 0, 0, rebase, room, 0, 0, 0, 0)


path = sys.argv[1]
code = bytearray(open(path, 'rb').read())
if sys.argv[2] == 'arm64e':
    struct.pack_into('<I', code, 8, 0x80000002)
    at, segments = 32, []
    for _ in range(struct.unpack_from('<I', code, 16)[0]):
        command, size = struct.unpack_from('<II', code, at)
        if command == 0x19:  # LC_SEGMENT_64
            segments.append(struct.unpack_from('<Q', code, at + 40)[0])
        if command == 0x80000022:  # LC_DYLD_INFO_ONLY
            chain(code, at, segments)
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
