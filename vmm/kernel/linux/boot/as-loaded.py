#!/usr/bin/env python3
"""The kernel file as uvm-vmm would load it, with the VMM's changes to it, to start it without KVM (try.sh).

    as-loaded.py VMM_HV KERNEL OUT        the changes come from UVM_VMM_* in the environment; VMM_HV is vmm/hv with the VMM's source
"""
import glob
import os
import struct
import subprocess
import sys
import tempfile

BASE = 0xFFFFFF8000000000
hv, kernel, out = sys.argv[1:]
data = bytearray(open(kernel, "rb").read())
with tempfile.TemporaryDirectory() as t:
    load, memory = os.path.join(t, "kcload"), os.path.join(t, "memory")
    subprocess.run(["clang", "-std=gnu11", "-w", "-O1", "-D_GNU_SOURCE", "-include", hv + "/linux/include/compat.h", "-I" + hv + "/linux/include", "-isystem", hv + "/src/include",
                    hv + "/tests/kcload.c", *glob.glob(hv + "/src/lib/firmware/kc*.c"), "-lpthread", "-o", load], check=True)
    subprocess.run([load, kernel, "11111111-2222-3333-4444-555555555555", "serial=3", memory], check=True, stdout=subprocess.DEVNULL)
    pos, changed = 32, 0
    with open(memory, "rb") as f:
        for _ in range(struct.unpack_from("<I", data, 16)[0]):
            command, size = struct.unpack_from("<II", data, pos)
            address, _, offset, length = struct.unpack_from("<4Q", data, pos + 24) if command == 0x19 else (0, 0, 0, 0)
            pos += size
            if length and address >= BASE:
                f.seek(address - BASE)
                new = f.read(length)
                changed += sum(a != b for a, b in zip(new, data[offset : offset + length]) if a != b) if new != data[offset : offset + length] else 0
                data[offset : offset + length] = new
print(f"{changed} bytes changed")
open(out, "wb").write(data)
