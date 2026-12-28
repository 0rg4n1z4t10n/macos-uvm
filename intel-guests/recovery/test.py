#!/usr/bin/env python3
"""test.py PROGRAM HOSTFS: recovery.c with disk images made here, their volume by vmm/hostbase's hostfs."""
import base64
import bz2
import hashlib
import os
import struct
import subprocess
import sys
import tempfile
import uuid
import zlib

program, hostfs = map(os.path.abspath, sys.argv[1:])


def lzss(data):
    out = bytearray()
    for i in range(0, len(data), 8):
        out += b"\xff" + data[i : i + 8]
    return bytes(out)


def lzvn(data):
    out, i = bytearray(), 0
    while i < len(data):
        n = min(len(data) - i, 271)
        out += (bytes([0xE0 | n]) if n < 16 else bytes([0xE0, n - 16])) + data[i : i + n]
        i += n
    return bytes(out + b"\x06" + bytes(7))


def macho(text, symbols, drivers, info):
    """A kernel with drivers behind it, or with their segments empty if there are none."""
    def segment(name, address, at, size):
        section = struct.pack("<16s16s2Q8I", b"__text", name, address, size, at, 0, 0, 0, 0, 0, 0, 0)
        return struct.pack("<2I16s4Q4I", 0x19, 152, name, address, size, at, size, 7, 7, 1, 0) + section

    base, end = 0xFFFFFF8000200000, len(text) + len(symbols)
    first, second = (end, end + len(drivers)) if drivers else (len(text), len(text))
    commands = (segment(b"__TEXT", base, 0, len(text)) + segment(b"__LINKEDIT", base + len(text), len(text), len(symbols))
                + segment(b"__PRELINK_TEXT", base + first, first, len(drivers)) + segment(b"__PRELINK_INFO", base + second, second, len(info)))
    head = struct.pack("<8I", 0xFEEDFACF, 0x01000007, 3, 2, 4, len(commands), 0, 0) + commands
    return head + text[len(head):] + symbols + drivers + info


def kernel(pack):
    text, symbols = os.urandom(3 << 20), os.urandom(1 << 16)
    plain = macho(text, symbols, b"", b"")
    body = macho(text, symbols, os.urandom(1 << 20), os.urandom(12345))
    if pack is None:
        return plain, body, body
    packed = {b"lzss": lzss, b"lzvn": lzvn}[pack](body)
    head = b"comp" + pack + struct.pack(">3I", zlib.adler32(body), len(body), len(packed))
    thin = head.ljust(0x180, b"\0") + packed
    fat = struct.pack(">2I", 0xCAFEBABE, 1) + struct.pack(">5I", 0x01000007, 3, 4096, len(thin), 12)
    return plain, body, fat.ljust(4096, b"\0") + thin


def udif(disk, method):
    chunks, data = b"", b""
    step = 512 * 512
    for at in range(0, len(disk), step):
        part = disk[at : at + step]
        if not any(part):
            kind, packed = 0, b""
        else:
            kind, packed = {"zlib": (0x80000005, zlib.compress(part)), "bz2": (0x80000006, bz2.compress(part)), "plain": (1, part)}[method]
        chunks += struct.pack(">2I4Q", kind, 0, at // 512, len(part) // 512, len(data), len(packed))
        data += packed
    chunks += struct.pack(">2I4Q", 0xFFFFFFFF, 0, len(disk) // 512, 0, len(data), 0)
    table = b"mish" + struct.pack(">I2QQ", 1, 0, len(disk) // 512, 0).ljust(196, b"\0") + struct.pack(">I", len(chunks) // 40) + chunks
    xml = b"<plist><dict><key>resource-fork</key><dict><key>blkx</key><array><dict><key>Data</key><data>\n%s</data></dict></array></dict></dict></plist>" % base64.encodebytes(table)
    koly = bytearray(512)
    koly[:4] = b"koly"
    struct.pack_into(">Q", koly, 0x18, 0)
    struct.pack_into(">2Q", koly, 0xD8, len(data), len(xml))
    struct.pack_into(">Q", koly, 0x1EC, len(disk) // 512)
    return data + xml + bytes(koly)


def package(image):
    """The package that a full installer's disk image comes in."""
    one = b'<file id="%d"><data><length>%d</length><offset>%d</offset><size>%d</size><encoding style="application/octet-stream"/></data><name>%s</name></file>'
    toc = b"<xar><toc>" + one % (1, 7, 20, 7, b"Scripts") + one % (2, len(image), 27, len(image), b"InstallESD.dmg") + b"</toc></xar>"
    packed = zlib.compress(toc)
    return struct.pack(">4s2H2QI", b"xar!", 28, 1, len(packed), len(toc), 1) + packed + bytes(27) + image


def volume(folder, path, content):
    """A disk with a GPT, and where its volume lies in it."""
    with open(f"{folder}/content", "wb") as f:
        f.write(content)
    with open(f"{folder}/spec", "w") as f:
        f.write(f"volume\tTest\ntree\t/usr/share/zoneinfo\t/usr/share/zoneinfo\nfile\t{folder}/content\t/{path}\n"
                f"file\t{folder}/spec\t/usr/lib/program\t0755\nfile\t{folder}/spec\t/usr/lib/libtest.dylib\t0644\nfile\t{folder}/spec\t/usr/lib/data\t0644\n")
    subprocess.run([hostfs, "image", f"{folder}/spec", f"{folder}/disk"], check=True, stdout=subprocess.DEVNULL)
    disk = open(f"{folder}/disk", "rb").read()
    first, last = struct.unpack_from("<2Q", disk, struct.unpack_from("<Q", disk, 512 + 72)[0] * 512 + 32)
    return disk, disk[first * 512 : (last + 1) * 512]


def apm(inside, block=512):
    def entry(start, count):
        return (b"PM\0\0" + struct.pack(">3I", 2, start, count)).ljust(block, b"\0")

    return struct.pack(">2sH", b"ER", block).ljust(block, b"\0") + entry(1, 63) + entry(64, len(inside) // block) + bytes(61 * block) + inside


def apm_as_on_discs(inside):
    return apm(inside, 2048)


def mbr(inside):
    return bytes(446) + struct.pack("<8B2I", 0, 254, 255, 255, 0xAF, 254, 255, 255, 2048, len(inside) // 512) + bytes(48) + b"\x55\xaa" + bytes(2047 * 512) + inside


OLD = "System/Library/Caches/com.apple.kext.caches/Startup/kernelcache"
NEW = "System/Library/PrelinkedKernels/prelinkedkernel"
for path, pack, method, wrap in ((OLD, b"lzss", "zlib", apm), (OLD, b"lzss", "bz2", apm_as_on_discs), (NEW, b"lzvn", "bz2", None), (NEW, None, "plain", bytes), (NEW, b"lzvn", "zlib", mbr)):
    with tempfile.TemporaryDirectory() as folder:
        plain, body, content = kernel(pack)
        disk, inside = volume(folder, path, content)
        space = uuid.UUID("b3e20f39-f292-11d6-97a4-00306543ecac").bytes
        wanted = str(uuid.UUID(bytes=hashlib.md5(space + inside[1024 + 104 : 1024 + 112]).digest(), version=3)).upper()
        disk = wrap(inside) if wrap else disk
        with open(f"{folder}/x.dmg", "wb") as f:
            f.write(udif(disk, method))
        print(subprocess.run([program, f"{folder}/x.dmg", f"{folder}/out"], check=True, stdout=subprocess.PIPE, text=True).stdout, end="")
        assert open(f"{folder}/out/disk.img", "rb").read() == disk, "another disk"
        assert open(f"{folder}/out/boot.kc", "rb").read() == body, "another kernel"
        assert open(f"{folder}/out/kernel", "rb").read() == plain, "another kernel without drivers"
        with open(f"{folder}/content", "ab") as f:
            f.write(bytes(1 << 20))
        if pack is not None:
            subprocess.run([program, "kernel", f"{folder}/content", f"{folder}/again"], check=True)
            assert open(f"{folder}/again", "rb").read() == body, "another kernel from a disk"
            subprocess.run([program, "plain", f"{folder}/again", f"{folder}/plain"], check=True)
            assert open(f"{folder}/plain", "rb").read() == plain, "another kernel without drivers"
        assert open(f"{folder}/out/boot-uuid").read() == wanted, "another UUID"
        listed = subprocess.run([program, "programs", f"{folder}/out/disk.img"], check=True, stdout=subprocess.PIPE, text=True).stdout.splitlines()
        assert "/usr/lib/program" in listed and "/usr/lib/libtest.dylib" in listed and not any("zoneinfo" in line for line in listed), "other programs"
        subprocess.run([program, "system", f"{folder}/out/disk.img", f"{folder}/system"], check=True, stdout=subprocess.DEVNULL)
        assert sorted(os.listdir(f"{folder}/system")) == ["boot-uuid", "boot.kc", "kernel"], "other files out of a disk"
        assert open(f"{folder}/system/boot.kc", "rb").read() == body and open(f"{folder}/system/boot-uuid").read() == wanted, "another system out of a disk"
        subprocess.run([program, "file", f"{folder}/out/disk.img", path, f"{folder}/one"], check=True)
        assert open(f"{folder}/one", "rb").read() == open(f"{folder}/content", "rb").read()[: -(1 << 20)], "another file out of a disk"
        assert subprocess.run([program, "file", f"{folder}/out/disk.img", path + "x", f"{folder}/one"], capture_output=True).returncode == 1, "a file that isn't there"
        for name, content in ("x.pkg", package(udif(disk, method))), ("y.dmg", udif(disk, method)):
            with open(f"{folder}/{name}", "wb") as f:
                f.write(content)
            subprocess.run([program, "disk", f"{folder}/{name}", f"{folder}/{name}.img"], check=True, stdout=subprocess.DEVNULL)
            assert open(f"{folder}/{name}.img", "rb").read() == disk, f"another disk out of {name}"
        with open(f"{folder}/x.pkg", "r+b") as f:
            f.truncate(1 << 20)
        assert subprocess.run([program, "disk", f"{folder}/x.pkg", f"{folder}/half"], capture_output=True).returncode == 1, "half a package"
        with open(f"{folder}/x.dmg", "r+b") as f:
            f.truncate(1 << 20)
        assert subprocess.run([program, f"{folder}/x.dmg", f"{folder}/out"], capture_output=True).returncode == 1, "half a file"
print("all good")
