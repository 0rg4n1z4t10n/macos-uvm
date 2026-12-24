#!/usr/bin/env python3
"""onedisk.py OUT PART[:GROW_MB]...: one raw GPT disk with a copy of each PART (a partition's device or a file) as an
APFS partition. The VMM's fast start shows the VM only two disks, so the work disk and the iOS runtime share one."""
import binascii, os, struct, subprocess, sys, uuid

SECTOR, ALIGN, CHUNK = 512, 1 << 20, 8 << 20
APFS = uuid.UUID("7C3457EF-0000-11AA-AA11-00306543ECAC").bytes_le


def size_of(path):
    if os.path.isfile(path):
        return os.path.getsize(path)
    out = subprocess.run(["diskutil", "info", path], capture_output=True, text=True, check=True).stdout
    return int(next(l for l in out.splitlines() if "Disk Size" in l).split("(")[1].split()[0])


def copy(src, out, at):
    done = 0
    with open(src, "rb", buffering=0) as f:
        while data := f.read(CHUNK):
            if data.count(0) != len(data):
                os.pwrite(out, data, at + done)
            done += len(data)
    return done


out, parts, at = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT | os.O_TRUNC, 0o644), [], ALIGN
for src in sys.argv[2:]:
    n = size_of(src)
    parts.append((src, at, n))
    at += (n + ALIGN - 1) // ALIGN * ALIGN
total = at + ALIGN
os.ftruncate(out, total)
last = total // SECTOR - 1
table = b"".join(APFS + uuid.uuid4().bytes_le + struct.pack("<QQQ", s // SECTOR, (s + n) // SECTOR - 1, 0) + ("part%d" % i).encode("utf-16le").ljust(72, b"\0")
                 for i, (_, s, n) in enumerate(parts)).ljust(128 * 128, b"\0")
disk = uuid.uuid4().bytes_le


def header(here, other, entries):
    h = struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x10000, 92, 0, 0, here, other, 34, last - 33, disk, entries, 128, 128, binascii.crc32(table))
    return (h[:16] + struct.pack("<I", binascii.crc32(h)) + h[20:]).ljust(SECTOR, b"\0")


mbr = bytes(446) + struct.pack("<B3sB3sII", 0, b"\0\2\0", 0xEE, b"\xff\xff\xff", 1, min(last, 0xFFFFFFFF)) + bytes(48) + b"\x55\xaa"
os.pwrite(out, mbr + header(1, last, 2) + table, 0)
os.pwrite(out, table + header(last, 1, last - 32), (last - 32) * SECTOR)
for src, s, n in parts:
    print("%s: %d MB copied to %d" % (src, copy(src, out, s) >> 20, s))
os.close(out)
