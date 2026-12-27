#!/usr/bin/env python3
"""who.py BUILD NAME...: the drivers whose program for Apple silicon holds these names, and what each does with them."""
import struct, sys
from kexts import arm64e, drivers
from look import volume

e, im, v = volume(sys.argv[1])
for w, d in drivers(v).items():
    if not d["exe"] or "OSKernelResource" in d["info"]:
        continue
    b = v.open(d["exe"])
    b = arm64e(b) if any(n.encode() in b for n in sys.argv[2:]) else None
    if not b:
        continue
    p = 32
    for _ in range(struct.unpack_from("<I", b, 16)[0]):
        c, s = struct.unpack_from("<2I", b, p)
        if c == 2:
            sym, n, st, _ = struct.unpack_from("<4I", b, p + 8)
            for i in range(n):
                x, t, sect, desc, val = struct.unpack_from("<IBBHQ", b, sym + 16 * i)
                name = b[st + x:b.index(b"\0", st + x)].decode("latin-1")
                if name in sys.argv[2:]:
                    print(w, d["info"].get("CFBundleVersion"), name, "type", hex(t), "section", sect, "desc", hex(desc), hex(val))
        p += s
    print("  ", w, "libraries", list(d["info"].get("OSBundleLibraries", {})))
l = drivers(v)
print("wanting AppleVPKeyStore or AppleKeyStore:", {w: [x for x in d["info"].get("OSBundleLibraries", {}) if "KeyStore" in x] for w, d in l.items() if any("KeyStore" in x for x in d["info"].get("OSBundleLibraries", {}))})
from kexts import wanted
print("in 12.0 beta 1's list:", [w for w in wanted() if "KeyStore" in w or "Credential" in w])
for w in ("com.apple.driver.AppleVPKeyStore", "com.apple.driver.AppleKeyStore", "com.apple.driver.AppleSEPKeyStore"):
    if w in l:
        print(w, l[w]["path"], l[w]["info"].get("IOKitPersonalities"))
