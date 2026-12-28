#!/usr/bin/env python3
"""corners11.py TOOL BUILD...: old/corners.c on the Metal bundle of each BUILD, and what differs afterwards, read by answer11.py's own reader. Also looks for any other user of the changed name and of the changed function. Names and counts only."""
import re, struct, subprocess, sys
from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
from kexts import arm64e
from look import volume
from answer11 import E, Loose, classes, sections, source

name = "AppleParavirtGPUMetalIOGPUFamily"
OLD, NEW = "areProgrammableSamplePositionsSupported", "isFramebufferReadSupported"
for build in sys.argv[2:]:
    raw = volume(build)[2].open(E + name + ".bundle/Contents/MacOS/" + name); a = "b" + build; open(a, "wb").write(raw)
    r = subprocess.run([sys.argv[1], a, a + ".new"], capture_output=True, text=True); print("##", build, len(raw), "bytes,", r.stdout.strip(), r.stderr.strip())
    if r.returncode: continue
    new = open(a + ".new", "rb").read(); assert len(new) == len(raw); places = [i for i in range(len(raw)) if raw[i] != new[i]]
    x, y = Loose(arm64e(raw)), Loose(arm64e(new)); before, after = ({c: {m: source(z, va, f) for m, va in got} for c, _, got, f in classes(z)} for z in (x, y))
    changed = {c: (set(before[c]) ^ set(after[c]), [m for m in before[c] if m in after[c] and before[c][m] != after[c][m]]) for c in before if before[c] != after[c]}
    assert changed == {"AppleParavirtDevice": ({OLD, NEW}, [])}, changed
    text = next(s for s in sections(x.head) if s[0] == "__text"); refs = next(s for s in sections(x.head) if s[0] == "__objc_selrefs")
    ref = next(refs[1] + i for i in range(0, refs[2], 8) if x.text(x.ptr(refs[1] + i)[0]) == OLD); ref2 = next(refs[1] + i for i in range(0, refs[2], 8) if x.text(x.ptr(refs[1] + i)[0]) == NEW); asked = 0; code = next(va for c, _, got, _ in classes(x) for m, va in got if m == OLD)
    md = Cs(CS_ARCH_ARM64, CS_MODE_ARM); md.skipdata = True; pages, uses, calls = {}, 0, 0
    for s, va, n in sections(x.head):
        if s not in ("__text", "__stubs", "__auth_stubs"): continue
        for i in md.disasm(x.at(va, n), va):
            o = i.op_str
            if i.mnemonic in ("adrp", "adr"): r, v = o.split(", #"); pages[r] = int(v, 16)
            if i.mnemonic in ("b", "bl", "cbz", "cbnz", "tbz", "tbnz") or i.mnemonic.startswith("b."): calls += o.split("#")[-1] == "0x%x" % code
            g = re.search(r"(?:\[|, )(x\d+)(?:, #(0x[0-9a-f]+|\d+))?\]?$", o)
            if g and g[1] in pages and i.mnemonic in ("ldr", "add"): at = pages[g[1]] + int(g[2] or "0", 0); uses += at == ref; asked += at == ref2
            if i.mnemonic == "ldr" and "#" in o and "[" not in o: at = int(o.split("#")[-1], 16); uses += at == ref; asked += at == ref2
            if i.mnemonic in ("adr",): at = pages[o.split(",")[0]]; uses += at == ref; asked += at == ref2; calls += pages[o.split(",")[0]] == code
    held = sum(x.ptr(va + i)[0] == code for s, va, n in sections(x.head) if s in ("__const", "__data", "__auth_got", "__got") for i in range(0, n - 7, 8))
    print("## %s: %d bytes differ; %s now gives %s; the file itself asks the old question %d times and the new one %d times, its code called %d times and pointed at %d times; every other answer the same" % (build, len(places), NEW, after["AppleParavirtDevice"][NEW], uses, asked, calls, held), flush=True)
