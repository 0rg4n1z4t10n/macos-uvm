#!/usr/bin/env python3
"""boot.py BUILD [WORD...]: the start-up files for VMs in Virtualization.framework beside each other: size, version, texts that only one has, and instructions that differ."""
import difflib, json, re, struct, sys
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from look import volume

FOLDER = "/System/Library/Frameworks/Virtualization.framework/Versions/A/Resources"
e, im, v = volume(sys.argv[1])
d = v.dir(v.find(FOLDER)[0])
print("##", e["version"], e["build"], sorted(d))
b = {n: v.content(d[n][0]) for n in d if n.startswith("AVP")}
words = lambda x: {t.decode() for t in re.findall(rb"[ -~]{5,}", x)}
for n, x in sorted(b.items()):
    print("FILE", n, len(x), "id", x[0x200:0x240].split(b"\0")[0], x[0x240:0x280].split(b"\0")[0], x[0x280:0x2C0].split(b"\0")[0])
md = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
pairs = [("AVPBooter.vmapple1.bin", "AVPBooter.vmapple2.bin"), ("AVPBooter.vmapple2.bin", "AVPBooter.vresearch1.bin")]
for p, q in pairs:
    if p not in b or q not in b:
        continue
    x, y = b[p], b[q]
    print("==", p, q)
    if len(x) == len(y):
        at = [i for i in range(0, len(x) - 3, 4) if x[i:i + 4] != y[i:i + 4]]
        print("words that differ", len(at))
        for i in at[:80]:
            t = [next((f"{o.mnemonic} {o.op_str}" for o in md.disasm(z[i:i + 4], i)), z[i:i + 4].hex()) for z in (x, y)]
            print("  ", hex(i), x[i:i + 4].hex(), y[i:i + 4].hex(), "|", t[0], "|", t[1])
    good = re.compile(r"[A-Za-z][A-Za-z0-9 _.,:%/\-]{4,}$")
    print("only", p, sorted(t for t in words(x) - words(y) if good.match(t))[:150])
    print("only", q, sorted(t for t in words(y) - words(x) if good.match(t))[:300])
for n, x in sorted(b.items()):
    if "SEP" in n:
        print("texts", n, sorted(t for t in words(x) if re.match(r"[A-Za-z][A-Za-z0-9 _.,:%/\-]{6,}$", t))[:150])
for w in sys.argv[2:]:
    for n, x in sorted(b.items()):
        print("WORD", w, n, sorted(t for t in words(x) if re.search(w, t))[:40])
