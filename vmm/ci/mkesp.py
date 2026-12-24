#!/usr/bin/env python3
"""mkesp.py DIR OUT.cdr [SIZE_MB]: a GPT disk with one FAT32 EFI system partition
that holds DIR. Writes the image directly: no disk image is attached or mounted
on the host, no root needed, and it takes a fraction of a second."""
import os, struct, sys, uuid, zlib

SEC = 512
ESP = uuid.UUID("C12A7328-F81F-11D2-BA4B-00A0C93EC93B")
FIRST = 2048
RESERVED = 32
DATE = ((2026 - 1980) << 9) | (1 << 5) | 1


def gpt(total, last):
    entries = struct.pack("<16s16sQQQ72s", ESP.bytes_le, uuid.uuid4().bytes_le, FIRST, last, 0,
                          "OPENCORE".encode("utf-16-le")).ljust(128 * 128, b"\0")
    disk = uuid.uuid4().bytes_le

    def header(me, other, table):
        h = struct.pack("<8sIIIIQQQQ16sQIII", b"EFI PART", 0x10000, 92, 0, 0, me, other, 34, total - 34,
                        disk, table, 128, 128, zlib.crc32(entries))
        return (h[:16] + struct.pack("<I", zlib.crc32(h)) + h[20:]).ljust(SEC, b"\0")

    mbr = b"\0" * 446 + struct.pack("<B3sB3sII", 0, b"\0\2\0", 0xEE, b"\xff\xff\xff", 1, min(total - 1, 0xFFFFFFFF))
    return mbr.ljust(510, b"\0") + b"\x55\xaa" + header(1, total - 1, 2) + entries, entries + header(total - 1, 1, total - 33)


def simple(name):
    base, dot, ext = name.partition(".")
    ok = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-~")
    return 0 < len(base) <= 8 and len(ext) <= 3 and bool(ext) == bool(dot) and set(base + ext) <= ok


def names(name, used):
    """The 32-byte entries that spell the name (long name parts first) and its short name."""
    if simple(name):
        base, _, ext = name.partition(".")
        short = (base.ljust(8) + ext.ljust(3)).encode()
        if short not in used:
            used.add(short)
            return b"", short
    base, _, ext = name.rpartition(".") if "." in name.lstrip(".") else (name, "", "")
    clean = lambda s: "".join(c for c in s.upper() if c.isascii() and (c.isalnum() or c in "_-"))
    for i in range(1, 10 ** 6):
        tail = "~%d" % i
        short = ((clean(base) or "FILE")[:8 - len(tail)] + tail).ljust(8).encode() + clean(ext)[:3].ljust(3).encode()
        if short not in used:
            break
    used.add(short)
    check = 0
    for b in short:
        check = (((check & 1) << 7) + (check >> 1) + b) & 0xFF
    u = name.encode("utf-16-le")
    if len(u) % 26:
        u = (u + b"\0\0").ljust((len(u) + 25) // 26 * 26, b"\xff")
    parts = [u[i:i + 26] for i in range(0, len(u), 26)]
    out = b""
    for n in range(len(parts), 0, -1):
        p = parts[n - 1]
        out += struct.pack("<B10sBBB12sH4s", n | (0x40 if n == len(parts) else 0), p[:10], 0x0F, 0, check, p[10:22], 0, p[22:])
    return out, short


def entry(short, attr, cluster, size):
    return struct.pack("<11sBBBHHHHHHHI", short, attr, 0, 0, 0, DATE, DATE, cluster >> 16, 0, DATE, cluster & 0xFFFF, size)


class Fat:
    def __init__(self, sectors):
        self.sectors, self.fatsz = sectors, 1
        while True:
            self.clusters = sectors - RESERVED - 2 * self.fatsz
            need = ((self.clusters + 2) * 4 + SEC - 1) // SEC
            if need <= self.fatsz:
                break
            self.fatsz = need
        if self.clusters < 65525:
            sys.exit("mkesp.py: too small for FAT32")
        self.fat, self.data = [0x0FFFFFF8, 0x0FFFFFFF], []

    def add(self, blob):
        n = max(1, (len(blob) + SEC - 1) // SEC)
        first = len(self.fat)
        if first + n > self.clusters + 2:
            sys.exit("mkesp.py: the files don't fit")
        self.fat += list(range(first + 1, first + n)) + [0x0FFFFFFF]
        self.data.append(blob.ljust(n * SEC, b"\0"))
        return first

    def tree(self, path, parent):
        """Directories are laid out before their contents, so '.' and '..' are known."""
        items = sorted((e for e in os.scandir(path) if e.name != ".DS_Store"), key=lambda e: e.name)
        used, spelled = set(), []
        for e in items:
            spelled.append((e, *names(e.name, used)))
        size = sum(len(l) + 32 for _, l, _ in spelled) + 32 + (32 if parent is None else 64)
        me = self.add(b"\0" * size)
        slot = len(self.data) - 1
        if parent is None:
            body = entry(b"OPENCORE   ", 0x08, 0, 0)
        else:
            body = entry(b".          ", 0x10, me, 0) + entry(b"..         ", 0x10, parent, 0)
        for e, long, short in spelled:
            if e.is_dir():
                body += long + entry(short, 0x10, self.tree(e.path, 0 if parent is None else me), 0)
            else:
                with open(e.path, "rb") as f:
                    blob = f.read()
                body += long + entry(short, 0x20, self.add(blob) if blob else 0, len(blob))
        self.data[slot] = body.ljust(len(self.data[slot]), b"\0")
        return me

    def image(self, root):
        boot = struct.pack("<3s8sHBHBHHBHHHIIIHHIHH12sBBBI11s8s", b"\xeb\x58\x90", b"MSWIN4.1", SEC, 1, RESERVED, 2, 0, 0, 0xF8,
                           0, 63, 255, FIRST, self.sectors, self.fatsz, 0, 0, root, 1, 6, b"", 0x80, 0, 0x29,
                           uuid.uuid4().int & 0xFFFFFFFF, b"OPENCORE   ", b"FAT32   ").ljust(510, b"\0") + b"\x55\xaa"
        free = self.clusters + 2 - len(self.fat)
        info = (b"RRaA".ljust(484, b"\0") + struct.pack("<4sII", b"rrAa", free, len(self.fat))).ljust(508, b"\0") + b"\0\0\x55\xaa"
        res = (boot + info).ljust(6 * SEC, b"\0") + (boot + info)
        fat = struct.pack("<%dI" % len(self.fat), *self.fat).ljust(self.fatsz * SEC, b"\0")
        return res.ljust(RESERVED * SEC, b"\0") + fat * 2 + b"".join(self.data)


def main():
    src, out = sys.argv[1:3]
    total = int(sys.argv[3] if len(sys.argv) > 3 else 64) * 2048
    last = total - 2048
    fat = Fat(last - FIRST + 1)
    root = fat.tree(src, None)
    head, tail = gpt(total, last)
    with open(out, "wb") as f:
        f.write(head)
        f.seek(FIRST * SEC)
        f.write(fat.image(root))
        f.seek((total - 33) * SEC)
        f.write(tail)


main()
