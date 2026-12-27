#!/usr/bin/env python3
"""boot.py BUILD [WORD...]: the start-up files for VMs in Virtualization.framework beside each other: size, version, texts that only one has, and instructions that differ."""
import collections, hashlib, re, subprocess, sys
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
        one = lambda z, i: next((f"{o.mnemonic} {o.op_str}" for o in md.disasm(z[i:i + 4], i)), z[i:i + 4].hex())
        moved, real = collections.Counter(), []
        for i in at:
            t = one(x, i), one(y, i)
            n = [re.fullmatch(r"(adrp?|bl?|ldr) (?:\S+, )?#(0x[0-9a-f]+)", u) for u in t]
            if all(n) and n[0].group(1) == n[1].group(1):
                moved[int(n[1].group(2), 16) - int(n[0].group(2), 16)] += 1
            else:
                real.append((i, *t))
        print("only moved", moved.most_common(5), "other", len(real))
        for i, t, u in real[:int(__import__("os").environ.get("SHOW", "140"))]:
            print("  ", hex(i), t, "|", u)
    good = re.compile(r"[A-Za-z][A-Za-z0-9 _.,:%/\-]{4,}$")
    print("only", p, sorted(t for t in words(x) - words(y) if good.match(t))[:150])
    print("only", q, sorted(t for t in words(y) - words(x) if good.match(t))[:300])
for n, x in sorted(b.items()):
    for m in re.finditer(rb"0\x82(..)0\x82", x, re.S):
        c = x[m.start():m.start() + 4 + int.from_bytes(m.group(1), "big")]
        t = subprocess.run(["openssl", "x509", "-inform", "DER", "-noout", "-subject", "-issuer", "-dates"], input=c, capture_output=True).stdout.decode()
        print("CERTIFICATE", n, hex(m.start()), len(c), hashlib.sha256(c).hexdigest()[:16], t.replace("\n", " | ") or "not one")
for n, x in sorted(b.items()):
    if "SEP" in n:
        print("texts", n, sorted(t for t in words(x) if re.match(r"[A-Za-z][A-Za-z0-9 _.,:%/\-]{6,}$", t))[:150])
for w in sys.argv[2:]:
    for n, x in sorted(b.items()):
        print("WORD", w, n, sorted(t for t in words(x) if re.search(w, t))[:40])
