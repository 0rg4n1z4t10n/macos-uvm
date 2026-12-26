#!/usr/bin/env python3
"""Wrap the test kernel as a kernel collection, the form uvm-vmm starts without firmware: mkkc.py ELF64 OUT"""
import struct
import sys

BASE = 0xFFFFFF8000000000
PAGE = 4096


def segment(name, address, size, offset, filled):
    return struct.pack("<II16sQQQQiiII", 0x19, 72, name, address, size, offset, filled, 7, 7, 0, 0)


elf = open(sys.argv[1], "rb").read()
entry, table = struct.unpack_from("<QQ", elf, 24)
kind, _, offset, address, _, size, memory = struct.unpack_from("<IIQQQQQ", elf, table)
if kind != 1 or address != 0x100000 or memory != size:
    sys.exit(f"{sys.argv[1]}: not one segment at 1 MB")
image = elf[offset : offset + size]
image += bytes(-len(image) % PAGE)
headers = 0x100000 + len(image)
registers = [0] * 21
registers[16] = BASE + entry
commands = [
    segment(b"__PRELINK_TEXT", BASE + 0x100000, len(image), PAGE, len(image)),
    # Twice the size in memory: the second page is not in the file and has to be zero.
    segment(b"__TEXT", BASE + headers, 2 * PAGE, 0, PAGE),
    struct.pack("<IIII21Q", 5, 184, 4, 42, *registers),
]
body = b"".join(commands)
header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x01000007, 3, 12, len(commands), len(body), 0, 0) + body
with open(sys.argv[2], "wb") as out:
    out.write(header.ljust(PAGE, b"\0") + image)
