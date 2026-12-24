#!/usr/bin/env python3
"""Make a multiboot file that starts our own XNU in QEMU or any multiboot loader, with boot.efi's hand-over.

    mkboot.py KERNEL OUT [--args BOOT_ARGS] [--ramdisk FILE] [--fresh-memory]      then: qemu-system-x86_64 -kernel OUT ...

The hand-over follows kcboot (vmm/hv/src/lib/firmware/kcboot.c). KERNEL is our own build, a plain Mach-O file or
a kernel collection made from it. Apple's kernel and collections don't belong here: macOS's licence keeps them on Macs.
"""
import argparse
import os
import pathlib
import struct
import subprocess
import tempfile
import zlib

HERE = pathlib.Path(__file__).resolve().parent
BASE = 0xFFFFFF8000000000
PAGE = 0x1000
FSB = 1_000_000_000
MH_EXECUTE, MH_FILESET = 2, 12
LC_SEGMENT_64, LC_UNIXTHREAD = 0x19, 5


def page_up(n):
    return (n + PAGE - 1) & ~(PAGE - 1)


def segments(data):
    magic, _, _, filetype, ncmds = struct.unpack_from("<5I", data)
    if magic != 0xFEEDFACF or filetype not in (MH_EXECUTE, MH_FILESET):
        raise SystemExit("not a 64-bit kernel or kernel collection")
    pos, found, entry = 32, [], None
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, pos)
        if cmd == LC_SEGMENT_64:
            name = data[pos + 8 : pos + 24].rstrip(b"\0").decode()
            found.append((name, *struct.unpack_from("<4Q", data, pos + 24)))
        elif cmd == LC_UNIXTHREAD:
            entry = struct.unpack_from("<Q", data, pos + 16 + 16 * 8)[0] - BASE
        pos += size
    return filetype, entry, [s for s in found if s[2]]


class Tree:
    def __init__(self):
        self.root = [[], []]

    def node(self, parent, name=None, **props):
        n = [[], []]
        if parent is not None:
            parent[1].append(n)
            self.prop(n, "name", name)
        return n

    @staticmethod
    def prop(node, name, value):
        if isinstance(value, str):
            value = value.encode() + b"\0"
        node[0].append((name, value))

    def flatten(self, node):
        out = struct.pack("<II", len(node[0]), len(node[1]))
        for name, value in node[0]:
            out += name.encode().ljust(32, b"\0") + struct.pack("<I", len(value)) + value + bytes(-len(value) % 4)
        for child in node[1]:
            out += self.flatten(child)
        return out


def utf16(s):
    return s.encode("utf-16-le") + b"\0\0"


def u32(n):
    return struct.pack("<I", n)


def u64(n):
    return struct.pack("<Q", n)


def guid(text):
    a, b, c, d, e = text.split("-")
    return struct.pack("<IHH", int(a, 16), int(b, 16), int(c, 16)) + bytes.fromhex(d + e)


ACPI20 = "8868E871-E4F1-11D3-BC22-0080C73C8881"
SMBIOS = "EB9D2D31-2D88-11D3-9A16-0090273FC14D"
RSDP_MARK, SMBIOS_MARK = 0x5F50534452565555, 0x5F534F49424D5355


def device_tree(args, runtime_services, ramdisk, fresh, defaults):
    t = Tree()
    root = t.root
    for k in ("name", "compatible", "model"):
        t.prop(root, k, "/" if k == "name" else "ACPI")
    chosen = t.node(root, "chosen")
    t.prop(chosen, "boot-args", args)
    t.prop(chosen, "random-seed", os.urandom(64))
    t.prop(chosen, "booter-name", "uvm-mkboot")
    t.prop(chosen, "machine-signature", u32(0))
    if fresh:
        t.prop(chosen, "uvm-fresh-memory", u32(1))
    memory_map = t.node(chosen, "memory-map")
    if ramdisk:
        t.prop(memory_map, "RAMDisk", u64(ramdisk[0]) + u64(ramdisk[1]))
    efi = t.node(root, "efi")
    t.prop(efi, "firmware-vendor", utf16("uvm"))
    t.prop(efi, "firmware-revision", u32(0x10000))
    t.prop(efi, "firmware-abi", "EFI64")
    t.prop(t.node(efi, "kernel-compatibility"), "x86_64", u32(1))
    t.prop(t.node(efi, "runtime-services"), "table", u64(runtime_services))
    tables = t.node(efi, "configuration-table")
    for name, mark, alias in ((ACPI20, RSDP_MARK, "ACPI_20"), (SMBIOS, SMBIOS_MARK, None)):
        n = t.node(tables, name)
        t.prop(n, "guid", guid(name))
        t.prop(n, "table", u64(mark))
        if alias:
            t.prop(n, "alias", alias)
    if defaults:
        node = t.node(root, "defaults")
        for name, value in (d.split("=") for d in defaults.split()):
            t.prop(node, name, u32(int(value, 0)))
    platform = t.node(efi, "platform")
    t.prop(platform, "Model", utf16("uvm"))
    t.prop(platform, "board-id", "uvm")
    t.prop(platform, "FSBFrequency", u64(FSB))
    return t.flatten(root)


def boot_args(args, **v):
    b = bytearray(PAGE)
    struct.pack_into("<HHBBH", b, 0, 1, 2, 64, 0, 0x79)
    b[8 : 8 + len(args)] = args.encode()
    struct.pack_into("<IIII", b, 1032, v["memory_map"], 0, 40, 1)
    struct.pack_into("<IIII", b, 1072, v["device_tree"], v["device_tree_size"], v["kaddr"], v["ksize"])
    struct.pack_into("<IIQI", b, 1088, v["runtime"] // PAGE, 2, (BASE | v["runtime"]) // PAGE, v["runtime"])
    struct.pack_into("<Q", b, MEMORY_SIZE_FIELD, 0)
    struct.pack_into("<Q", b, MEMORY_SIZE_FIELD + 8, FSB)
    struct.pack_into("<I", b, CSR_FIELD, 0xFEF)
    struct.pack_into("<Q", b, 1256, v["collection"])
    return b


KSLIDE_FIELD = 1108
MEMORY_SIZE_FIELD = KSLIDE_FIELD + 4 + 16 + 16
CSR_FIELD = MEMORY_SIZE_FIELD + 8 + 8 + 8 + 4 + 4


def runtime(pa):
    """EFI system table whose services all return EFI_UNSUPPORTED, and their code page."""
    data, code = bytearray(PAGE), bytearray(PAGE)
    code[:11] = bytes.fromhex("48b80300000000000080c3")
    services, tables, vendor = pa + 0x100, pa + 0x200, pa + 0x300
    data[0x200:0x230] = guid(ACPI20) + u64(RSDP_MARK) + guid(SMBIOS) + u64(SMBIOS_MARK)
    data[0x300:0x308] = utf16("uvm")
    body = struct.pack("<QIIII", 0x56524553544E5552, 0x20046, 24 + 14 * 8, 0, 0) + u64(BASE | (pa + PAGE)) * 14
    data[0x100 : 0x100 + len(body)] = body[:16] + u32(zlib.crc32(body)) + body[20:]
    table = struct.pack("<QIIIIQ", 0x5453595320494249, 0x20046, 120, 0, 0, BASE | vendor)
    table += struct.pack("<Q", 0x10000) + bytes(48) + u64(BASE | services) + u64(0) + u64(2) + u64(BASE | tables)
    data[: len(table)] = table[:16] + u32(zlib.crc32(table)) + table[20:]
    return data, code


def build_stub(at, handover):
    fields = ",".join(hex(n) for n in handover)
    with tempfile.TemporaryDirectory() as d:
        out = pathlib.Path(d, "stub")
        pathlib.Path(d, "h.c").write_text(f"const unsigned handover[] = {{{fields}}};\n")
        subprocess.run(["clang", "-target", "i386-elf", "-m32", "-Os", "-ffreestanding", "-fno-pic", "-mno-sse", "-nostdlib",
                        "-fuse-ld=lld", "-static", "-Wl,--oformat=binary", f"-Wl,-Ttext={at:#x}", f"-Wl,--section-start=.start={at:#x}",
                        "-Wl,-e,start", f"-Wl,-T,{HERE / 'stub.ld'}", f"-Wl,--defsym=at={at:#x}",
                        str(HERE / "stub.c"), str(pathlib.Path(d, "h.c")), "-o", str(out)], check=True)
        return out.read_bytes()


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("kernel")
    p.add_argument("out")
    p.add_argument("--args", default="serial=3 debug=0x8 startup_debug=1 -v")
    p.add_argument("--ramdisk", help="file the kernel gets as md0; boot with rd=md0 to use it as the root")
    p.add_argument("--fresh-memory", action="store_true", help="tell the kernel that all free memory reads as zero (proposals/0202)")
    p.add_argument("--defaults", help='numbers for the kernel\'s PE_get_default: "kern.maxvnodes=20000 kern.maxkfsevents=512"')
    o = p.parse_args()
    data = pathlib.Path(o.kernel).read_bytes()
    filetype, entry, segs = segments(data)
    low = min(s[1] for s in segs) - BASE
    kernel_end = page_up(max(s[1] + s[2] for s in segs) - BASE)
    disk = pathlib.Path(o.ramdisk).read_bytes() if o.ramdisk else b""
    area = kernel_end + page_up(len(disk))
    at = {"boot_args": area, "device_tree": area + PAGE, "memory_map": area + 5 * PAGE, "runtime": area + 7 * PAGE}
    end = area + 9 * PAGE
    tree = device_tree(o.args, at["runtime"] + 0x100, (kernel_end, page_up(len(disk))) if disk else None, o.fresh_memory, o.defaults)
    assert len(tree) <= 4 * PAGE
    collection = next(s[1] for s in segs if s[0] == "__TEXT") if filetype == MH_FILESET else 0
    args = boot_args(o.args, kaddr=low, ksize=end - low, device_tree_size=len(tree), collection=collection, **at)
    rt_data, rt_code = runtime(at["runtime"])

    def marks(blob, base, mark):
        i = bytes(blob).index(u64(mark))
        return base + i

    handover = [entry, at["boot_args"], at["memory_map"], at["boot_args"] + 1036, at["boot_args"] + MEMORY_SIZE_FIELD,
                low, end, at["runtime"], at["runtime"] + PAGE,
                marks(tree, at["device_tree"], RSDP_MARK), marks(rt_data, at["runtime"], RSDP_MARK),
                marks(tree, at["device_tree"], SMBIOS_MARK), marks(rt_data, at["runtime"], SMBIOS_MARK)]
    chunks = [(s[1] - BASE, data[s[3] : s[3] + s[4]], s[2]) for s in segs]
    chunks += [(at["boot_args"], bytes(args), PAGE), (at["device_tree"], tree, 4 * PAGE), (at["memory_map"], b"", 2 * PAGE),
               (at["runtime"], bytes(rt_data), PAGE), (at["runtime"] + PAGE, bytes(rt_code), PAGE)]
    if disk:
        chunks.append((kernel_end, disk, page_up(len(disk))))
    stub = build_stub(end, handover)
    chunks.append((end, stub, len(stub) + 2 * PAGE))
    chunks.sort()

    offset, headers, body = 0x2000, b"", []
    for pa, blob, size in chunks:
        headers += struct.pack("<8I", 1, offset, pa, pa, len(blob), size, 7, PAGE)
        body.append((offset, blob))
        offset = page_up(offset + len(blob))
    flags = 0x2
    elf = b"\x7fELF\1\1\1" + bytes(9) + struct.pack("<HHIIIIIHHHHHH", 2, 3, 1, end, 52, 0, 0, 52, 32, len(chunks), 0, 0, 0)
    head = (elf + headers).ljust(0x1000, b"\0") + struct.pack("<III", 0x1BADB002, flags, -(0x1BADB002 + flags) & 0xFFFFFFFF)
    with open(o.out, "wb") as f:
        f.write(head)
        for pos, blob in body:
            f.seek(pos)
            f.write(blob)
    print(f"{o.out}: kernel {low:#x}-{area:#x}, boot_args {area:#x}, stub {end:#x}")


if __name__ == "__main__":
    main()
