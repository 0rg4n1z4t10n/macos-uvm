#!/usr/bin/env python3
"""lists.py DIR: made-up lists without code for our own kernel: all (every object numbered), quiet classes only, and the trap."""
import pathlib, sys
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
import gen
def codeless(kexts, pers, filler):
    t = gen.make(kexts, pers, filler, 1)
    t["_PrelinkInfoDictionary"].pop()
    for k in t["_PrelinkInfoDictionary"]:
        for n in ("CFBundleExecutable", "_PrelinkExecutableLoadAddr", "_PrelinkExecutableSize", "_PrelinkKmodInfo", "AppleSecurityExtension"): k.pop(n, None)
        for i, p in enumerate(k.get("IOKitPersonalities", {}).values()):
            if p["IOProviderClass"] in ("IOResources", "IOMedia"): p["IOProviderClass"] = "IOUSBDevice"
    return t
d = pathlib.Path(sys.argv[1]); d.mkdir(exist_ok=True)
t = codeless(239, 3000, 6)
for m in ("all", "used"): (d / m).write_bytes(gen.text(t, m).encode() + b"\0")
(d / "small").write_bytes(gen.text(codeless(80, 300, 6), "all").encode() + b"\0")
def one(module, listed, libs=None):
    k = [{"CFBundleIdentifier": "com.apple.made.up.here", "CFBundleVersion": "1.0", "IOKitPersonalities": {"p": {"CFBundleIdentifier": module, "IOClass": "Nowhere", "IOProviderClass": "IOResources", "IOMatchCategory": "Nowhere"}}}]
    if listed: k.append({"CFBundleIdentifier": module, "CFBundleVersion": "1.0", **(libs or {})})
    return gen.text({"_PrelinkInfoDictionary": k, "_PrelinkKCID": bytes(range(16))}, "none").encode() + b"\0"
(d / "trap").write_bytes(one("com.apple.made.up.gone", False))
(d / "listed").write_bytes(one("com.apple.made.up.gone", True))
