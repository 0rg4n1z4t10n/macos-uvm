#!/usr/bin/env python3
"""Disassemble functions of a kernel collection by symbol name, naming call
targets and the C strings that rip-relative loads point at. Needs capstone.
Usage: kcdis.py KC SYMBOL..."""
import bisect, struct, sys
import capstone

kc = open(sys.argv[1], "rb").read()


def commands(off):
    n = struct.unpack_from("<I", kc, off + 16)[0]
    p = off + 32
    for _ in range(n):
        cmd, size = struct.unpack_from("<II", kc, p)
        yield cmd, p, size
        p += size


segs, syms = [], []
for cmd, p, size in commands(0):
    if cmd == 0x19:
        vmaddr, vmsize, fileoff, filesize = struct.unpack_from("<QQQQ", kc, p + 24)
        segs.append((vmaddr, vmaddr + filesize, fileoff))
    if cmd != 0x80000035:
        continue
    fileoff = struct.unpack_from("<Q", kc, p + 16)[0]
    for c2, q, _ in commands(fileoff):
        if c2 == 0x2:
            symoff, nsyms, stroff, _ = struct.unpack_from("<IIII", kc, q + 8)
            for i in range(nsyms):
                strx, typ, _, _, value = struct.unpack_from("<IBBHQ", kc, symoff + 16 * i)
                if typ & 0x0e == 0x0e and value:
                    syms.append((value, kc[stroff + strx:stroff + strx + 200].split(b"\0")[0].decode(errors="replace")))
syms.sort()
keys = [s[0] for s in syms]
byname = {n: v for v, n in syms}


def off(va):
    for a, b, fo in segs:
        if a <= va < b:
            return fo + va - a
    return None


def name(a):
    i = bisect.bisect_right(keys, a) - 1
    return "%s+%#x" % (syms[i][1], a - syms[i][0]) if i >= 0 else "?"


def cstr(va):
    o = off(va)
    if o is None:
        return None
    s = kc[o:o + 120].split(b"\0")[0]
    return s.decode() if s and all(32 <= c < 127 for c in s) else None


lo = min(a for a, _, _ in segs)
hdr = next(a for a, _, fo in segs if fo == 0)
md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
for sym in sys.argv[2:]:
    start = byname.get(sym)
    if start is None:
        print("%s: not found" % sym)
        continue
    i = bisect.bisect_right(keys, start)
    end = keys[i] if i < len(keys) else start + 0x400
    end = min(end, start + 0x1000)
    o = off(start)
    print("==== %s %#x-%#x" % (sym, start, end))
    for ins in md.disasm(kc[o:o + end - start], start):
        note = ""
        if ins.mnemonic in ("call", "jmp") and ins.op_str.startswith("0x"):
            note = name(int(ins.op_str, 16))
        elif "rip +" in ins.op_str or "rip -" in ins.op_str:
            d = ins.op_str.split("rip ")[1].split("]")[0].replace(" ", "")
            t = ins.address + ins.size + int(d, 16)
            s = cstr(t)
            note = '"%s"' % s if s else name(t)
            o = off(t)
            if ins.mnemonic == "mov" and o is not None and not s:
                v = struct.unpack_from("<Q", kc, o)[0]
                if v >> 63 == 0 and v & 0x3fffffff:
                    note += "  -> %s | %s" % (name(lo + (v & 0x3fffffff)), name(hdr + (v & 0x3fffffff)))
        print("  %#x: %-6s %-40s %s" % (ins.address, ins.mnemonic, ins.op_str, note))
