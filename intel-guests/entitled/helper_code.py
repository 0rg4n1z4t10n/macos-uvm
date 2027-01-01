#!/usr/bin/env python3
"""helper_code.py BUILD ARCH texts PATTERN | code ADDRESS...: what the helper of Virtualization.framework does around its processor emulator. Uses vzcode.py of compat/virtualmac1, on PYTHONPATH."""
import bisect, re, struct, sys

from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from intel import HELPER, halves
from look import volume
from vzcode import from_file

e, im, v = volume(sys.argv[1])
b = halves(v.open(HELPER))[sys.argv[2]]
print("##", e["version"], e["build"], sys.argv[2])
if sys.argv[3] == "texts":
    for t in sorted({m.group().decode() for m in re.finditer(rb"[ -~]{4,400}", b)}):
        if re.search(sys.argv[4], t) and not (len(sys.argv) > 5 and re.search(sys.argv[5], t)):
            print("TEXT", t)
    sys.exit()
p = from_file(b, sys.argv[2])
parts = [(a, n, s) for s, a, n in p.lines if s in ("__cstring", "__const", "__objc_methname", "__oslogstring")]


def text(a):
    for at, n, s in parts:
        if at <= a < at + n:
            t = p.read(a, 160).split(b"\0")[0]
            return repr(t.decode()) if len(t) > 2 and all(31 < x < 127 for x in t) else s
    return ""


md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
md.skipdata = True
for w in sys.argv[4:]:
    a = int(w, 16)
    i = bisect.bisect_right(p.list, a) - 1
    end = p.list[i + 1] if i + 1 < len(p.list) else p.list[i] + 4000
    code = p.read(p.list[i], min(end - p.list[i], 14000))
    print("#### function", hex(p.list[i]), len(code), code[:8].hex())
    page = {}
    for q in md.disasm(code, p.list[i]):
        note, o = "", q.op_str.replace("#", "").split(", ")
        if q.mnemonic == "adrp":
            page[o[0]] = int(o[1], 16)
        elif q.mnemonic == "add" and len(o) == 3 and o[1] in page and o[2].startswith("0x"):
            note = text(page[o[1]] + int(o[2], 16))
            page[o[0]] = page[o[1]] + int(o[2], 16)
        elif q.mnemonic == "ldr" and len(o) == 3 and o[1].strip("[") in page:
            note = hex(page[o[1].strip("[")] + int(o[2].strip("]!"), 16)) if o[2].strip("]!").startswith("0x") else ""
        elif q.mnemonic in ("mov", "movk") and len(o) > 1 and o[1].startswith("0x") and len(o[1]) > 5:
            h = int(o[1], 16)
            note = repr(h.to_bytes((h.bit_length() + 7) // 8, "little"))
        print(hex(q.address), q.mnemonic, q.op_str, "; " + note if note else "")
