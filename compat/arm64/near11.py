#!/usr/bin/env python3
"""near11.py BUILD BUNDLE EXECUTABLE:PLACE...: what a driver's function asks for and calls. PLACE is an offset into the code segment or a function's name. Prints names, field offsets and which answer leads where, no code. Runs in the folder compat/virtualmac1."""
import bisect, struct, sys
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from kexts import arm64e
from look import volume

_, im, v = volume(sys.argv[1])
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)


class Driver:
    def __init__(self, path):
        b = self.b = arm64e(v.open("/System/Library/Extensions/" + path))
        self.fixups, self.imports = 0, []
        self.segments, self.names, self.bound, p, symbols, ext = [], {}, {}, 32, [], (0, 0)
        for _ in range(struct.unpack_from("<I", b, 16)[0]):
            c, s = struct.unpack_from("<2I", b, p)
            if c == 0x19:
                va, _, at, size = struct.unpack_from("<4Q", b, p + 24)
                self.segments.append((va, at, size, b[p + 8:p + 24].rstrip(b"\0").decode()))
            if c == 2:
                at, n, st, _ = struct.unpack_from("<4I", b, p + 8)
                for i in range(n):
                    x, kind, _, _, value = struct.unpack_from("<IBBHQ", b, at + 16 * i)
                    name = b[st + x:b.index(b"\0", st + x)].decode()
                    symbols.append(name)
                    if kind & 0x0E == 0x0E and not kind & 0xE0 and value:
                        self.names[value] = name
            if c == 0xB:
                ext = struct.unpack_from("<2I", b, p + 8 + 14 * 4)
            if c == 0x80000034:
                self.fixups = struct.unpack_from("<I", b, p + 8)[0]
            p += s
        if self.fixups:
            _, _, table, text, count, _, _ = struct.unpack_from("<7I", b, self.fixups)
            for i in range(count):
                at = self.fixups + text + (struct.unpack_from("<I", b, self.fixups + table + 4 * i)[0] >> 9)
                self.imports.append(b[at:b.index(b"\0", at)].decode())
        for i in range(ext[1]):
            at, what = struct.unpack_from("<iI", b, ext[0] + 8 * i)
            if what >> 27 & 1:
                self.bound[at] = symbols[what & 0xFFFFFF]
        self.places = sorted(self.names)

    def at(self, va):
        return next((off + va - lo for lo, off, size, _ in self.segments if lo <= va < lo + size), None)

    def code(self, va):
        return next(md.disasm(self.b[self.at(va):][:4], va), None)

    def target(self, va):
        """The name of a function, through a stub if need be."""
        if va in self.names:
            return self.names[va]
        page = {}
        for q in range(va, va + 16, 4):
            x = self.code(q)
            if not x:
                break
            r = x.op_str.replace("[", "").replace("]", "").split(", ")
            if x.mnemonic == "adrp":
                page[r[0]] = int(r[1][1:], 16)
            if x.mnemonic in ("add", "ldr") and r[1] in page:
                page[r[0]] = page[r[1]] + (int(r[2][1:], 16) if len(r) > 2 else 0)
                if self.held(page[r[0]]):
                    return self.held(page[r[0]])
        return hex(va)

    def held(self, va):
        """The name of what a pointer in the driver's data points to."""
        o = self.at(va)
        if va in self.bound or not o:
            return self.bound.get(va)
        v = struct.unpack_from("<Q", self.b, o)[0]
        if self.fixups and v >> 62 & 1:
            return self.imports[v & 0xFFFF] if v & 0xFFFF < len(self.imports) else None
        return self.names.get(v & 0xFFFFFFFF)

    def slot(self, table, n):
        return self.held(table + 16 + n) or "?"


for one in sys.argv[2:]:
    if one.endswith("?"):
        d = Driver(one[:-1])
        print(one, " ".join(f"{d.names[a]}:{(d.places[i + 1] if i + 1 < len(d.places) else a) - a:#x}" for i, a in enumerate(d.places) if "MetaClass" not in d.names[a] and "metaClass" not in d.names[a] and "GLOBAL" not in d.names[a]))
        continue
    path, _, where = one.partition(":")
    d = Driver(path)
    print(path, len(d.places), "names", len(d.bound) + len(d.imports), "imports")
    text = next(s for s in d.segments if s[3] == "__TEXT_EXEC")
    tables = {}
    for lo, off, size, name in d.segments:
        for va in range(lo, lo + size - 24 if name.startswith("__DATA") else lo, 8):
            first, second = d.held(va), d.held(va + 8)
            if first and second and second.endswith("D0Ev") and first[:-4] == second[:-4]:
                tables[second[4:-4]] = va - 16
    for o in where.split(","):
        a = next((x for x, n in d.names.items() if n == o), None) or text[0] + int(o, 16)
        i = bisect.bisect_right(d.places, a) - 1
        start = d.places[i]
        end = d.places[i + 1] if i + 1 < len(d.places) else a + 64
        name = d.names[start]
        cls = next((t for t in sorted(tables, key=len, reverse=True) if name.startswith("__ZN" + t)), None)
        print(f" {o} = {name} +{a - start:#x} of {end - start:#x}")
        page, slots, given, kept = {}, {}, {}, {}
        for q in range(start, end, 4):
            x = d.code(q)
            if not x:
                continue
            r = x.op_str.replace("[", "").replace("]!", "").replace("]", "").split(", ")
            say = None
            if x.mnemonic == "adrp":
                page[r[0]] = int(r[1][1:], 16)
            elif x.mnemonic == "add" and r[1] in page and r[-1].startswith("#"):
                va = page[r[0]] = page[r[1]] + int(r[-1][1:], 16)
                f = d.at(va)
                t = d.b[f:f + 90].split(b"\0")[0] if f else b""
                if len(t) > 3 and all(31 < c < 127 or c == 10 for c in t):
                    say = f"names {t.decode()!r}"
            elif x.mnemonic == "ldr" and len(r) == 3 and r[1] == "x16" and r[2].startswith("#"):
                slots[r[0]] = int(r[2][1:], 16)
            elif x.mnemonic == "ldr" and len(r) == 2 and r[1] == "x16":
                slots[r[0]] = 0
            elif x.mnemonic == "ldr" and len(r) == 3 and r[1] == "x16" and "]!" in x.op_str:
                slots[r[0]] = int(r[2][1:], 16)
            elif x.mnemonic == "bl":
                say = "calls " + d.target(int(x.op_str[1:], 16))
            elif x.mnemonic.startswith("blr"):
                n = slots.get(r[0])
                say = f"calls method {n:#x} (here {d.slot(tables[cls], n) if cls else '?'})" if n is not None else "calls a pointer"
            elif x.mnemonic in ("cbz", "cbnz", "tbz", "tbnz"):
                say = f"{'if not set' if x.mnemonic in ('cbz', 'tbz') else 'if set'}, on to +{int(x.op_str.split('#')[-1], 16) - start:#x}" + (f" bit {r[1][1:]}" if x.mnemonic[0] == "t" else "")
            for n in range(8) if q == start else ():
                kept[f"x{n}"] = f"argument {n}"
            wide = [y.replace("w", "x", 1) if y[:1] == "w" and y[1:].isdigit() else y for y in r]
            if x.mnemonic[:2] == "cb" and wide[0] in kept:
                say = (say or "") + f" ({kept[wide[0]]})"
            elif x.mnemonic in ("cmp", "cmn", "tst", "ccmp"):
                say = "compares " + ", ".join(kept.get(y, y if y[0] == "#" else "a value") for y in wide[:2])
            elif x.mnemonic[:2] == "b.":
                say = f"{x.mnemonic[2:]}: on to +{int(x.op_str[1:], 16) - start:#x}"
            elif x.mnemonic == "b":
                say = f"on to +{int(x.op_str[1:], 16) - start:#x}"
            elif x.mnemonic.startswith("br"):
                say = f"goes to method {slots.get(r[0], -1):#x} with " + ", ".join(f"{k}: {v}" for k, v in sorted(kept.items()) if k < "x5")
            elif x.mnemonic[:3] == "ldr" and wide[1:2] and wide[1] in kept and "argument" in kept[wide[1]]:
                say = f"reads {kept[wide[1]]} at {wide[2] if len(wide) > 2 else 0}"
            if x.mnemonic == "bl" or x.mnemonic[:3] == "blr":
                say = (say or "") + " with " + ", ".join(f"{k}: {kept[k]}" for k in ("x1", "x2", "x3", "x4", "x5") if k in kept)
                kept = {k: v for k, v in kept.items() if int(k[1:]) > 18}
            elif x.mnemonic in ("mov", "movz") and len(wide) == 2 and (wide[1] in kept or wide[1][0] == "#"):
                kept[wide[0]] = kept.get(wide[1], wide[1])
            elif x.mnemonic[:3] == "ldr" and wide[1:2] and wide[1] in kept:
                kept[wide[0]] = f"[{kept[wide[1]]} at {wide[2] if len(wide) > 2 else 0}]"
            elif x.mnemonic[:2] not in ("st", "cm", "cb", "tb", "b.", "ts", "cc") and x.mnemonic != "b":
                kept.pop(wide[0], None)
            if x.mnemonic == "mov" and r[0] in ("w1", "w2", "w3", "x1", "x2") and r[-1].startswith("#"):
                given[r[0][1]] = r[-1][1:]
            elif r and r[0] in ("w1", "w2", "w3", "x1", "x2") and x.mnemonic[:2] not in ("st", "cm", "bl"):
                given.pop(r[0][1], None)
            elif x.mnemonic in ("and", "ands", "tst", "ubfx") and "#" in x.op_str:
                say = "mask " + ", ".join(y for y in r if y[0] == "#")
            elif x.mnemonic in ("cmp", "ccmp") and "#" in x.op_str:
                say = "against " + r[1]
            elif end - start <= 0x60 and x.mnemonic in ("mov", "add", "sub", "lsl", "mul", "madd", "orr", "movz") and "sp" not in x.op_str:
                say = f"number {x.mnemonic} {x.op_str}"
            if say and say.startswith("calls"):
                say += "".join(f" #{k}={given[k]}" for k in sorted(given))
                given = {}
            if say:
                print(f"   +{q - start:#x} {say}")
