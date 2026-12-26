#!/usr/bin/env python3
"""Write a 66 MiB stand-in for a kernel collection: a 64-bit Mach-O header, noise
and a Darwin version string. Holds nothing of Apple's. Usage: fake-kc.py OUT"""
import random, struct, sys

random.seed(1)
kc = bytearray(random.randbytes(66 << 20))
kc[:32] = struct.pack("<8I", 0xFEEDFACF, 0x01000007, 3, 12, 0, 0, 0, 0)
version = b"Darwin Kernel Version 24.6.0: "
kc[20 << 20:(20 << 20) + len(version)] = version
open(sys.argv[1], "wb").write(kc)
