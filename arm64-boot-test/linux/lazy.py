#!/usr/bin/env python3
"""lazy.py FILE [--check]: writes into each stub helper where its function stands in the list of late bindings.

zig's linker leaves 0 there. macOS 12 and later bind everything at the start and never look; before that every call would end in the list's first function.
"""
import struct
import sys

LC_SEGMENT_64, LC_DYLD_INFO, LC_DYLD_INFO_ONLY = 0x19, 0x22, 0x80000022
LOAD_W16, BRANCH = 0x18000050, 0b000101


def uleb(d, at):
    value = shift = 0
    while True:
        b = d[at]
        at += 1
        value |= (b & 0x7F) << shift
        shift += 7
        if not b & 0x80:
            return value, at


def bindings(d, start, size, segments):
    """(offset in the list, address of the pointer) of each late binding."""
    at, first, address, found = start, start, None, []
    while at < start + size:
        op, low = d[at] & 0xF0, d[at] & 0x0F
        at += 1
        if op == 0x00:
            first = at
        elif op in (0x20, 0x60, 0x80):
            _, at = uleb(d, at)
        elif op == 0x40:
            at = d.index(0, at) + 1
        elif op == 0x70:
            offset, at = uleb(d, at)
            address = segments[low][0] + offset
        elif op == 0x90:
            found.append((first - start, address))
        elif op not in (0x10, 0x30, 0x50):
            raise SystemExit("lazy.py: unknown binding step %#x" % op)
    return found


def places(d):
    if len(d) < 32 or d[:4] != b"\xcf\xfa\xed\xfe":
        raise SystemExit("lazy.py: not a program for one processor")
    at, segments, lazy = 32, [], (0, 0)
    for _ in range(struct.unpack_from("<I", d, 16)[0]):
        cmd, size = struct.unpack_from("<II", d, at)
        if cmd == LC_SEGMENT_64:
            segments.append(struct.unpack_from("<QQQQ", d, at + 24))
        elif cmd in (LC_DYLD_INFO, LC_DYLD_INFO_ONLY):
            lazy = struct.unpack_from("<II", d, at + 32)
        at += size

    def in_file(address):
        for start, _, offset, length in segments:
            if start <= address < start + length:
                return address - start + offset
        raise SystemExit("lazy.py: %#x is in no part of the file" % address)

    for offset, pointer in bindings(d, *lazy, segments):
        helper = in_file(struct.unpack_from("<Q", d, in_file(pointer))[0])
        load, branch = struct.unpack_from("<II", d, helper)
        if load != LOAD_W16 or branch >> 26 != BRANCH:
            raise SystemExit("lazy.py: no stub helper at %#x" % helper)
        yield helper + 8, offset


def main():
    with open(sys.argv[1], "rb") as f:
        d = bytearray(f.read())
    wrong = [(at, offset) for at, offset in places(d) if struct.unpack_from("<I", d, at)[0] != offset]
    if sys.argv[2:] == ["--check"]:
        return bool(wrong)
    for at, offset in wrong:
        struct.pack_into("<I", d, at, offset)
    if wrong:
        with open(sys.argv[1], "r+b") as f:
            f.write(d)
    return 0


if __name__ == "__main__":
    sys.exit(main())
