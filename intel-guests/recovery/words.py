#!/usr/bin/env python3
"""words.py PROGRAM WORD...: which methods and functions of an Intel program use a string with WORD in it, what else they name and call, in their order, with
the conditions and numbers between. Reads names and flow, runs nothing. Needs capstone."""
import re, struct, sys
import capstone
from capstone.x86 import X86_OP_IMM, X86_OP_MEM, X86_REG_RIP

data = open(sys.argv[1], "rb").read()
if data[:4] == b"\xca\xfe\xba\xbe":
    for i in range(struct.unpack(">I", data[4:8])[0]):
        kind, _, at, size, _ = struct.unpack_from(">5I", data, 8 + 20 * i)
        if kind == 0x01000007:
            data = data[at:at + size]
            break
segments, sections, tables, p = [], {}, {}, 32
for _ in range(struct.unpack_from("<I", data, 16)[0]):
    cmd, size = struct.unpack_from("<2I", data, p)
    if cmd == 0x19:
        segments.append(struct.unpack_from("<4Q", data, p + 24))
        for s in range(p + 72, p + size, 80):
            name = data[s:s + 16].rstrip(b"\0").decode()
            address, length, at, _, _, _, flags, first, stub = struct.unpack_from("<2Q7I", data, s + 32)
            sections[name] = address, length, at, flags & 0xFF, first, stub
    elif cmd in (2, 0xB, 0x26):
        tables[cmd] = struct.unpack_from("<18I" if cmd == 0xB else "<4I" if cmd == 2 else "<2I", data, p + 8)
    p += size


def place(a):
    for base, size, at, _ in segments:
        if base <= a < base + size:
            return at + a - base


def text(a):
    o = place(a)
    if o is None:
        return None
    s = data[o:data.find(b"\0", o)]
    return s.decode(errors="replace") if s and all(32 <= c < 127 or c in (9, 10) for c in s) else None


def pointer(a):
    o = place(a)
    return None if o is None else struct.unpack_from("<Q", data, o)[0]


def inside(name, a):
    s = sections.get(name)
    return s is not None and s[0] <= a < s[0] + s[1]


symbols, count, strings, _ = tables[2]
indirect = tables[0xB][12]


def symbol(i):
    n = struct.unpack_from("<I", data, symbols + 16 * i)[0]
    return data[strings + n:data.find(b"\0", strings + n)].decode()


names = {}
for name in ("__stubs", "__got", "__la_symbol_ptr", "__nl_symbol_ptr"):
    if name in sections:
        address, length, _, _, first, stub = sections[name]
        step = stub or 8
        for i in range(length // step):
            k = struct.unpack_from("<I", data, indirect + 4 * (first + i))[0]
            if k < count:
                names[address + i * step] = symbol(k).lstrip("_")

starts = set()
o, a = tables[0x26][0], segments[1][0]
end = o + tables[0x26][1]
while o < end:
    v = shift = 0
    while True:
        b = data[o]
        o += 1
        v |= (b & 0x7F) << shift
        shift += 7
        if not b & 0x80:
            break
    if v == 0:
        break
    a += v
    starts.add(a)
starts = sorted(starts)

methods = {}
if "__objc_const" in sections and "__objc_classlist" in sections:
    address, length = sections["__objc_classlist"][:2]
    for i in range(0, length, 8):
        c = pointer(address + i)
        for kind, k in ("-", c), ("+", pointer(c)):
            if k is None or place(k) is None:
                continue
            ro = pointer(k + 32) & ~7
            owner, list_ = text(pointer(ro + 24)), pointer(ro + 32)
            if list_:
                each, n = struct.unpack_from("<2I", data, place(list_))
                for m in range(n):
                    sel, _, imp = struct.unpack_from("<3Q", data, place(list_) + 8 + (each & 0xFFFC) * m)
                    methods[imp] = "%s[%s %s]" % (kind, owner, text(sel))

md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_64)
md.detail = True
base, length, at = sections["__text"][:3]


def said(a):
    if inside("__objc_selrefs", a):
        return "@selector(%s)" % text(pointer(a))
    if inside("__cfstring", a):
        return '@"%s"' % text(pointer(a + 16))
    if inside("__objc_classrefs", a):
        return "class " + str(text(pointer((pointer(pointer(a) + 32) & ~7) + 24)) if pointer(a) and place(pointer(a)) else "(another library's)")
    if a in names:
        return names[a]
    if inside("__cstring", a):
        return '"%s"' % text(a)
    if inside("__const", a) or inside("__literal8", a):
        o = place(a)
        return "number %g" % struct.unpack_from("<d", data, o)[0]


def told(start, stop):
    out = []
    for i in md.disasm(data[at + start - base:at + stop - base], start):
        what = None
        for op in i.operands:
            if op.type == X86_OP_MEM and op.mem.base == X86_REG_RIP:
                what = said(i.address + i.size + op.mem.disp)
            elif op.type == X86_OP_IMM and i.mnemonic == "call":
                what = names.get(op.imm) or methods.get(op.imm) or "sub_%x" % op.imm
        if i.mnemonic == "call":
            out.append("%5x call %s" % (i.address - start, what or i.op_str))
        elif i.mnemonic[0] == "j":
            out.append("%5x %s %s" % (i.address - start, i.mnemonic, "%x" % (i.operands[0].imm - start) if i.operands[0].type == X86_OP_IMM else ""))
        elif what:
            out.append("%5x %s" % (i.address - start, what))
        elif i.mnemonic in ("cmp", "test", "ret"):
            out.append("%5x %s %s" % (i.address - start, i.mnemonic, i.op_str))
    return out


for n, start in enumerate(starts):
    stop = starts[n + 1] if n + 1 < len(starts) else base + length
    lines = told(start, stop)
    name = methods.get(start, "sub_%x" % start)
    if any(w in name or any(w in line for line in lines) for w in sys.argv[2:]):
        print("== %s, %d bytes" % (name, stop - start))
        print("\n".join(line[:170] for line in lines[:260]))
