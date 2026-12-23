#!/usr/bin/env python3
"""todisk.py IN.raw OUT.raw: put an old Apple-partition-map image on a GPT disk.

Recovery images up to macOS 10.12 use Apple's old partition map, which UEFI
firmware can't read. Images that already have a GPT are left alone (exit 3).
"""
import binascii, os, shutil, struct, sys, uuid

SEC = 512
HFS = uuid.UUID("48465300-0000-11AA-AA11-00306543ECAC").bytes_le


def apm_hfs(f):
    for block in (512, 2048, 4096):
        f.seek(block)
        first = f.read(SEC)
        if first[:2] != b"PM":
            continue
        for i in range(struct.unpack(">I", first[4:8])[0]):
            f.seek(block * (1 + i))
            e = f.read(SEC)
            start, count = struct.unpack(">II", e[8:16])
            if e[48:80].rstrip(b"\0") in (b"Apple_HFS", b"Apple_HFSX"):
                return start * block // SEC, count * block // SEC
        raise SystemExit("no Apple_HFS partition")
    return None


def is_volume(f):
    f.seek(1024)
    return f.read(2) in (b"H+", b"HX")


def write_gpt(out, start, count, total):
    entry = HFS + uuid.uuid4().bytes_le + struct.pack("<QQQ", start, start + count - 1, 0) + "BaseSystem".encode("utf-16-le").ljust(72, b"\0")
    table = entry.ljust(128 * 128, b"\0")
    crc = binascii.crc32(table)
    guid = uuid.uuid4().bytes_le

    def header(me, other, tab):
        h = struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x10000, 92, 0, 0, me, other, 34, total - 34, guid, tab, 128, 128, crc)
        return (h[:16] + struct.pack("<I", binascii.crc32(h)) + h[20:]).ljust(SEC, b"\0")

    mbr = bytearray(SEC)
    mbr[446:462] = struct.pack("<B3sB3sII", 0, b"\0\2\0", 0xEE, b"\xff\xff\xff", 1, min(total - 1, 0xFFFFFFFF))
    mbr[510:512] = b"\x55\xaa"
    out.seek(0)
    out.write(bytes(mbr) + header(1, total - 1, 2) + table)
    out.seek((total - 33) * SEC)
    out.write(table + header(total - 1, 1, total - 33))


with open(sys.argv[1], "rb") as f:
    part = apm_hfs(f)
    if part is None and is_volume(f):
        part = (0, os.path.getsize(sys.argv[1]) // SEC)
    if part is None:
        f.seek(SEC)
        if f.read(8) != b"EFI PART":
            raise SystemExit("neither an Apple nor a GUID partition map")
        print("already a GPT disk")
        sys.exit(3)
    start = 2048
    total = (start + part[1] + 34 + 2047) // 2048 * 2048
    with open(sys.argv[2], "wb") as out:
        out.truncate(total * SEC)
        out.seek(start * SEC)
        f.seek(part[0] * SEC)
        left = part[1] * SEC
        while left:
            b = f.read(min(left, 1 << 22))
            if not b:
                break
            out.write(b)
            left -= len(b)
        write_gpt(out, start, part[1], total)
    print("moved the HFS+ volume (%d MB) from sector %d to a GPT disk" % (part[1] // 2048, part[0]))
