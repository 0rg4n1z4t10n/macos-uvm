#!/usr/bin/env python3
"""outcomes.py IMAGES NAME,... VERSION...: a small function of a version's kernel as a table: under which conditions it gives back what. Describes behaviour, prints no code."""
import json, plistlib, re, struct, sys, tempfile
import capstone
from checks import Code
from facts import unwrap
from image import Image

MD = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
NOT = {"eq": "ne", "ne": "eq", "hi": "ls", "ls": "hi", "hs": "lo", "lo": "hs", "ge": "lt", "lt": "ge", "gt": "le", "le": "gt", "mi": "pl", "pl": "mi"}
SAY = {"eq": "==", "ne": "!=", "hi": ">", "ls": "<=", "hs": ">=", "lo": "<", "ge": ">=", "lt": "<", "gt": ">", "le": "<=", "mi": "<0", "pl": ">=0"}


class Table:
    def __init__(self, c, f, end, most=400):
        self.c, self.f, self.end, self.out, self.most = c, f, end, [], most
        o = c.offset(f)
        self.code = {i.address: i for i in MD.disasm(c.k[o:o + end - f], f)}
        self.walk(f, {"x%d" % i: "arg%d" % i for i in range(8)}, {}, None, [], [], 0)

    @staticmethod
    def reg(r):
        return "x" + r[1:] if re.fullmatch(r"w\d+", r) else r

    def get(self, s, r):
        return "0" if r in ("wzr", "xzr") else s.get(self.reg(r), "?")

    def value(self, s, t):
        return str(int(t[1:], 0)) if t[0] == "#" else self.get(s, t.split(",")[0])

    def end_(self, conds, did, what):
        self.out.append((conds, did, what))

    def walk(self, at, s, m, flags, conds, did, n):
        s, m, conds, did, seen = dict(s), dict(m), list(conds), list(did), 0
        while len(self.out) < self.most:
            n += 1
            i = self.code.get(at)
            if i is None or n > 900:
                return self.end_(conds, did, "goes on to " + self.c.name(at) if i is None else "long")
            op, a = i.mnemonic, [x.strip() for x in re.split(r",\s*(?![^\[]*\])", i.op_str)] if i.op_str else []
            nxt = at + 4
            if op in ("ret", "retaa", "retab"):
                return self.end_(conds, did, "gives " + s.get("x0", "?"))
            if op == "brk":
                return self.end_(conds, did, "stops")
            if op == "bl" or op == "b":
                to = int(a[0][1:], 0)
                if op == "bl" or not self.f <= to < self.end:
                    name = self.c.name(self.c.real(to))
                    call = "%s(%s)" % (name.strip("_"), ", ".join(s.get("x%d" % k, "?") for k in range(3))) if "eval" not in name else name
                    if op == "b":
                        return self.end_(conds, did, "gives " + call)
                    did.append(call[:120])
                    seen += 1
                    for k in range(1, 18):
                        s.pop("x%d" % k, None)
                    s["x0"] = name.strip("_")[:40] + "()"
                    for key in [k for k in m if "sp" in k]:
                        pass
                else:
                    nxt = to
            elif op.startswith("b.") or op in ("cbz", "cbnz", "tbz", "tbnz"):
                if op.startswith("b."):
                    c = op[2:]
                    yes = "%s %s %s" % (flags[0], SAY.get(c, c), flags[1]) if flags else "?" + c
                    no = "%s %s %s" % (flags[0], SAY.get(NOT.get(c, c), c), flags[1]) if flags else "?not " + c
                elif op[0] == "c":
                    v = self.get(s, a[0])
                    yes, no = (v + " == 0", v + " != 0") if op == "cbz" else (v + " != 0", v + " == 0")
                else:
                    v, bit = self.get(s, a[0]), a[1][1:]
                    yes, no = ("%s bit%s off" % (v, int(bit, 0)), "%s bit%s on" % (v, int(bit, 0)))
                    if op == "tbnz":
                        yes, no = no, yes
                to = int(a[-1][1:], 0)
                known = {x for x in conds}
                sure = re.fullmatch(r"(-?\d+) (==|!=|<|>|<=|>=) (-?\d+)", yes)
                if sure:
                    if eval(yes):
                        nxt = to
                elif yes in known:
                    nxt = to
                elif no not in known:
                    self.walk(to, s, m, flags, conds + [yes], did, n)
                    conds.append(no)
            elif op in ("cmp", "subs") and (op == "cmp" or a[0] in ("wzr", "xzr")):
                flags = (self.get(s, a[-2] if op == "subs" else a[0]), self.value(s, a[-1] if len(a) < 3 or op == "subs" else a[1]))
            elif op == "cmn":
                flags = (self.get(s, a[0]), "-" + self.value(s, a[1]))
            elif op == "tst":
                flags = ("%s & %s" % (self.get(s, a[0]), hex(int(a[1][1:], 0)) if a[1][0] == "#" else self.get(s, a[1])), "0")
            elif op == "ccmp":
                flags = ("(%s %s %s and %s)" % (flags[0], SAY.get(a[3], a[3]), flags[1], self.get(s, a[0])) if flags else "?", self.value(s, a[1]))
            elif op in ("cset", "csel", "csinc", "csetm"):
                c = "%s %s %s" % (flags[0], SAY.get(a[-1], a[-1]), flags[1]) if flags else "?"
                s[self.reg(a[0])] = "(%s)" % c if op != "csel" and op != "csinc" else "(%s ? %s : %s)" % (c, self.get(s, a[1]), self.get(s, a[2]) + ("+1" if op == "csinc" else ""))
            elif op in ("mov", "movz", "movn") and len(a) >= 2:
                s[self.reg(a[0])] = self.value(s, a[1])
            elif op in ("adrp", "adr"):
                s[self.reg(a[0])] = "@%x" % int(a[1][1:], 0)
            elif op in ("add", "sub") and a[2][0] == "#" and len(a) == 3:
                b, d = self.get(s, a[1]) if a[1] != "sp" else "sp", int(a[2][1:], 0) * (1 if op == "add" else -1)
                if b[0] == "@" and "+" not in b:
                    v = int(b[1:], 16) + d
                    o = self.c.offset(v)
                    t = self.c.k[o:o + 60].split(b"\0")[0] if o else b""
                    s[self.reg(a[0])] = repr(t.decode()) if len(t) > 2 and all(32 <= z < 127 for z in t) else "@%x" % v
                else:
                    s[self.reg(a[0])] = "%s+%#x" % (b, d)
            elif op in ("and", "ubfx", "lsr", "orr", "ands", "bic", "eor") and len(a) >= 3:
                s[self.reg(a[0])] = "(%s %s %s)" % (self.get(s, a[1]), {"and": "&", "ands": "&", "ubfx": "bit", "lsr": ">>", "orr": "|"}.get(op, op), ":".join(hex(int(x[1:], 0)) if x[0] == "#" else self.get(s, x) for x in a[2:]))
                if op == "ands":
                    flags = (s[self.reg(a[0])], "0")
            elif op.startswith("ld") and "[" in i.op_str:
                w = re.search(r"\[(\w+)(?:, #?(-?\w+))?", i.op_str)
                b, d = ("sp" if w[1] == "sp" else self.get(s, w[1])), int(w[2], 0) if w[2] and re.fullmatch(r"-?(0x)?[0-9a-f]+", w[2]) else 0
                for k, r in enumerate(a[:-1] if a[-1][0] == "[" else [a[0]]):
                    key = "%s+%#x" % (b, d + 8 * k)
                    s[self.reg(r)] = m.get(key, "[%s]" % key)
            elif op.startswith("st") and "[" in i.op_str:
                w = re.search(r"\[(\w+)(?:, #?(-?\w+))?", i.op_str)
                b, d = ("sp" if w[1] == "sp" else self.get(s, w[1])), int(w[2], 0) if w[2] and re.fullmatch(r"-?(0x)?[0-9a-f]+", w[2]) else 0
                for k, r in enumerate(a[:-1] if a[-1][0] == "[" else [a[0]]):
                    key = "%s+%#x" % (b, d + 8 * k)
                    m[key] = self.get(s, r)
                    if b.startswith("arg"):
                        did.append("%s := %s" % (key, m[key]))
            elif op in ("autiasp", "paciasp", "pacibsp", "autibsp", "nop", "xpaci", "xpacd", "movk", "autda", "pacda", "autia", "blraa", "blr"):
                if op.startswith("blr"):
                    did.append("a call by pointer")
                    s["x0"] = "pointer()"
            elif a and re.fullmatch(r"[wx]\d+", a[0]):
                s[self.reg(a[0])] = "?"
            at = nxt


def main():
    images, names = json.load(open(sys.argv[1])), sys.argv[2].split(",")
    for version in sys.argv[3:]:
        im = Image(next(e["url"] for e in images if e["version"] == version))
        man = next(i["Manifest"] for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap")
        with tempfile.TemporaryDirectory() as d:
            c = Code(unwrap(im.file(man["KernelCache"]["Info"]["Path"]), d, "k").read_bytes())
        every = sorted(set(c.calls) | set(c.starts))
        print("=====", version, flush=True)
        for n, f in enumerate(every):
            if c.name(f) in names and c.offset(f):
                end = next((x for x in every[n + 1:] if x > f and x in set(c.starts)), f + 0x1000)
                t = Table(c, f, min(end, f + 0x1800))
                print("##", c.name(f), len(t.out), "ways")
                lines = {}
                for conds, did, what in t.out:
                    lines.setdefault((" and ".join(x for x in conds if "stack_chk" not in x), what), did)
                for (cs, what), did in list(lines.items())[:120]:
                    print("  ", what, "| if", cs[:1100] or "always", "|", "; ".join(x for x in did if ":=" in x)[:200])


main()
