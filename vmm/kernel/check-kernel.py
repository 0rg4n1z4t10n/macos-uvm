#!/usr/bin/env python3
import argparse
import os
import plistlib
import re
import struct
import subprocess
import sys

CPU_TYPE_X86_64 = 0x01000007
MH_EXECUTE = 2
MH_TWOLEVEL = 0x80
MH_PIE = 0x200000
LC_SYMTAB = 0x2
LC_UNIXTHREAD = 0x5
LC_DYSYMTAB = 0xB
LC_LOAD_DYLINKER = 0xE
LC_SEGMENT_64 = 0x19
LC_UUID = 0x1B
LC_SEGMENT_SPLIT_INFO = 0x1E
LC_VERSION_MIN_MACOSX = 0x24
LC_BUILD_VERSION = 0x32
LC_MAIN = 0x80000028
SPLIT_SEG_V2 = 0x7F

SHARED_WITH_KEXTS = [
    "_TrustCache",
    "_TrustCacheMutableRuntime",
    "_TrustCacheRuntime",
    "_TrustCacheQueryToken",
    "_TrustCacheInterface",
    "_amfi",
]


class Kernel:
    def __init__(self, path):
        self.path = path
        data = open(path, "rb").read()
        magic, count = struct.unpack(">II", data[:8])
        if magic == 0xCAFEBABE:
            for i in range(count):
                cpu, _, offset, size, _ = struct.unpack(">5I", data[8 + 20 * i : 28 + 20 * i])
                if cpu == CPU_TYPE_X86_64:
                    data = data[offset : offset + size]
                    break
        self.data = data
        magic, cpu, _, self.filetype, ncmds, _, self.flags, _ = struct.unpack("<8I", data[:32])
        if magic != 0xFEEDFACF or cpu != CPU_TYPE_X86_64:
            sys.exit(f"{path}: not an x86_64 Mach-O file")
        self.commands = {}
        self.segments = {}
        self.sections = {}
        pos = 32
        for _ in range(ncmds):
            cmd, size = struct.unpack("<II", data[pos : pos + 8])
            body = data[pos : pos + size]
            self.commands.setdefault(cmd, body)
            if cmd == LC_SEGMENT_64:
                name = body[8:24].rstrip(b"\0").decode()
                vmaddr, vmsize = struct.unpack("<QQ", body[24:40])
                self.segments[name] = (vmaddr, vmsize)
                for i in range(struct.unpack("<I", body[64:68])[0]):
                    sect = body[72 + 80 * i : 152 + 80 * i]
                    sectname = sect[:16].rstrip(b"\0").decode()
                    size_, offset = struct.unpack("<QI", sect[40:52])
                    self.sections[(name, sectname)] = (offset, size_)
            pos += size
        self.symbols = self.read_symbols()

    def section(self, segment, section):
        offset, size = self.sections.get((segment, section), (0, 0))
        return self.data[offset : offset + size]

    def read_symbols(self):
        if LC_SYMTAB not in self.commands:
            return set()
        symoff, nsyms, stroff, strsize = struct.unpack("<4I", self.commands[LC_SYMTAB][8:24])
        strings = self.data[stroff : stroff + strsize]
        found = set()
        for i in range(nsyms):
            strx, kind, _, _, _ = struct.unpack("<IBBHQ", self.data[symoff + 16 * i : symoff + 16 * i + 16])
            if kind & 0xE0 or kind & 0x0E == 0:
                continue
            found.add(strings[strx : strings.index(b"\0", strx)].decode())
        return found

    def symbol_sets(self):
        raw = self.section("__LINKINFO", "__symbolsets")
        if not raw:
            return {}
        return {s["CFBundleIdentifier"]: s for s in plistlib.loads(raw)["SymbolsSets"]}

    def version(self):
        match = re.search(rb"Darwin Kernel Version [^\0]*", self.data)
        return match.group().decode() if match else ""


def requirement_failures(kernel, version):
    commands = kernel.commands
    split = b""
    if LC_SEGMENT_SPLIT_INFO in commands:
        offset, size = struct.unpack("<II", commands[LC_SEGMENT_SPLIT_INFO][8:16])
        split = kernel.data[offset : offset + size]
    platform = 1 if LC_VERSION_MIN_MACOSX in commands else 0
    if LC_BUILD_VERSION in commands:
        platform = struct.unpack("<I", commands[LC_BUILD_VERSION][8:12])[0]
    hib = kernel.segments.get("__HIB", (0, 0))
    text = kernel.segments.get("__TEXT", (0, 0))
    relocations = struct.unpack("<I", commands[LC_DYSYMTAB][76:80])[0] if LC_DYSYMTAB in commands else 0
    checks = [
        ("is an executable", kernel.filetype == MH_EXECUTE),
        ("is position independent", kernel.flags & MH_PIE),
        ("has a flat namespace", not kernel.flags & MH_TWOLEVEL),
        ("has LC_UUID", LC_UUID in commands),
        ("starts from LC_UNIXTHREAD", LC_UNIXTHREAD in commands and LC_MAIN not in commands),
        ("has no dynamic linker", LC_LOAD_DYLINKER not in commands),
        ("is built for macOS", platform == 1),
        ("has split segment info v2", split[:1] == bytes([SPLIT_SEG_V2])),
        ("has relocations for sliding", relocations > 0),
        ("has no __PAGEZERO", "__PAGEZERO" not in kernel.segments),
        ("has __HIB below __TEXT", hib[1] and hib[0] + hib[1] <= text[0]),
        ("has __PRELINK_TEXT and __PRELINK_INFO", {"__PRELINK_TEXT", "__PRELINK_INFO"} <= set(kernel.segments)),
        ("has __LINKINFO,__symbolsets", kernel.symbol_sets()),
        (f"says Darwin Kernel Version {version}", kernel.version().startswith(f"Darwin Kernel Version {version}:")),
    ]
    return [text for text, passed in checks if not passed]


def symbol_set_failures(kernel, version):
    failures = []
    for bundle, symbol_set in sorted(kernel.symbol_sets().items()):
        if symbol_set["CFBundleVersion"] != version:
            failures.append(f"{bundle} has version {symbol_set['CFBundleVersion']}")
        for symbol in symbol_set["Symbols"]:
            name = (symbol.get("AliasTarget") or symbol.get("SymbolName", "")).strip()
            if name and name not in kernel.symbols:
                failures.append(f"{bundle} exports {name}, which the kernel does not define")
    return failures


def symbol_names(symbol_set):
    return {s.get("SymbolName", "").strip() or s["SymbolPrefix"] + "*" for s in symbol_set["Symbols"]}


def compare_symbol_sets(ours, apple):
    mine, theirs = ours.symbol_sets(), apple.symbol_sets()
    for bundle in sorted(set(mine) | set(theirs)):
        a = symbol_names(mine[bundle]) if bundle in mine else set()
        b = symbol_names(theirs[bundle]) if bundle in theirs else set()
        lost = sorted(n for n in b - a if n.endswith("*") or n in apple.symbols)
        print(f"{bundle}: {len(a)} exports, Apple {len(b)}, missing here {len(lost)}, only here {len(a - b)}")
        for name in lost:
            print(f"  missing: {name}")
        for name in sorted(a - b):
            print(f"  only here: {name}")


def layouts(dwarfdump, kernel_path):
    dsym = os.path.join(kernel_path + ".dSYM", "Contents/Resources/DWARF", os.path.basename(kernel_path))
    if not os.path.isfile(dsym):
        return {}
    found = {}
    for name in SHARED_WITH_KEXTS:
        out = subprocess.run(
            [dwarfdump, "--arch=x86_64", f"--find={name}", "--show-children", dsym],
            check=True, stdout=subprocess.PIPE, universal_newlines=True,
        ).stdout
        for entry in re.split(r"\n(?=0x[0-9a-f]+: DW_TAG_structure_type)", "\n" + out):
            head, *members = re.split(r"\n0x[0-9a-f]+: +DW_TAG_member", entry)
            size = re.search(r"DW_AT_byte_size\s+\((\w+)\)", head)
            if f'"{name}"' not in head or not size:
                continue
            fields = []
            for member in members:
                label = re.search(r'DW_AT_name\s+\("([^"]*)"\)', member)
                offset = re.search(r"DW_AT_data_member_location\s+\((\w+)\)", member)
                fields.append((label.group(1) if label else "", int(offset.group(1), 0) if offset else -1))
            found[name] = (int(size.group(1), 0), fields)
            break
    return found


def layout_failures(dwarfdump, ours, apple):
    mine, theirs = layouts(dwarfdump, ours.path), layouts(dwarfdump, apple.path)
    failures = []
    for name in SHARED_WITH_KEXTS:
        if name not in mine or name not in theirs:
            print(f"struct {name}: not compared, no debug info in {'ours' if name not in mine else 'Apple'}")
        elif mine[name] != theirs[name]:
            failures.append(f"struct {name} is {mine[name]}, Apple's is {theirs[name]}")
        else:
            print(f"struct {name}: same layout, {mine[name][0]} bytes")
    return failures


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("kernel")
    parser.add_argument("apple_kernel")
    parser.add_argument("--version", required=True)
    parser.add_argument("--dwarfdump", default="dwarfdump")
    args = parser.parse_args()

    ours = Kernel(args.kernel)
    print(ours.version())
    failures = requirement_failures(ours, args.version) + symbol_set_failures(ours, args.version)
    if os.path.isfile(args.apple_kernel):
        apple = Kernel(args.apple_kernel)
        print(apple.version())
        compare_symbol_sets(ours, apple)
        failures += layout_failures(args.dwarfdump, ours, apple)
    else:
        print(f"no Apple kernel to compare with: {args.apple_kernel}")
    for failure in failures:
        print(f"FAILED: {failure}")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
