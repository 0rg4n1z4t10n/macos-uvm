#!/usr/bin/env python3
"""gen.py OUT [kexts personalities filler ids seed]: a made-up kext list. ids: all (every object numbered), used, none."""
import random, sys, base64
class Ser:
    """Numbers objects the way IOCFSerialize-like writers do: equal strings and numbers become IDREFs."""
    def __init__(s, ids): s.ids, s.seen, s.n, s.used = ids, {}, 0, set()
    def tag(s, name, v, attr=""):
        if s.ids == "none": return f"<{name}{attr}>", None
        k = (name, attr, repr(v))
        if k in s.seen: s.used.add(s.seen[k]); return None, s.seen[k]
        i = s.n; s.n += 1; s.seen[k] = i
        return f'<{name}{attr} ID="{i}">', i
    def go(s, v, out):
        if v is True or v is False: out.append("<true/>" if v else "<false/>"); return
        if isinstance(v, (dict, list)):
            name = "dict" if isinstance(v, dict) else "array"
            if s.ids == "none": out.append(f"<{name}>")
            else: out.append(f'<{name} ID="{s.n}">'); s.n += 1
            for k in v:
                if name == "dict": out.append(f"<key>{k}</key>"); s.go(v[k], out)
                else: s.go(k, out)
            out.append(f"</{name}>"); return
        name, attr, body = ("string", "", v) if isinstance(v, str) else ("data", "", base64.b64encode(v).decode()) if isinstance(v, bytes) else ("integer", ' size="64"', hex(v))
        t, i = s.tag(name, v, attr)
        if t is None: out.append(f'<{name}{attr} IDREF="{i}"/>')
        else: out.append(f"{t}{body}</{name}>")
def make(kexts, pers, filler, seed):
    r = random.Random(seed); classes = ["IOPCIDevice", "IOResources", "IOUSBHostDevice", "IOUSBHostInterface", "IOMedia", "IOHIDInterface", "IOBlockStorageDevice", "AppleSmartBattery"]
    ids = [f"com.apple.made.up.K{i}" for i in range(kexts)]; out = []
    for i, b in enumerate(ids):
        k = {"CFBundleIdentifier": b, "CFBundleVersion": f"{r.randrange(1, 9)}.0.{r.randrange(9)}", "CFBundleExecutable": f"K{i}", "CFBundlePackageType": "KEXT", "CFBundleName": f"K{i}",
             "BuildMachineOSBuild": "24A336", "DTSDKName": "macosx15.0", "DTXcode": "1620", "DTCompiler": "com.apple.compilers.llvm.clang.1_0", "NSHumanReadableCopyright": f"Copyright {2000 + i % 25} Made Up",
             "_PrelinkExecutableLoadAddr": 0xffffff8000200000 + (i << 16), "_PrelinkExecutableSize": 65536 + i, "_PrelinkKmodInfo": 0xffffff8000204000 + (i << 16), "_PrelinkBundlePath": f"/System/Library/Extensions/K{i}.kext",
             "OSBundleLibraries": {l: "1.0" for l in ["com.apple.kpi.iokit", *r.sample(ids[:i], min(i, r.randrange(4)))]}}
        if i % 9 == 0: k["OSBundleRequired"] = "Root"
        if i % 40 == 7: k["AppleSecurityExtension"] = True
        out.append(k)
    out.append({"CFBundleIdentifier": "com.apple.kpi.iokit", "CFBundleVersion": "24.6.0", "OSKernelResource": True, "OSBundleCompatibleVersion": "8.0.0"})
    hosts = [k for i, k in enumerate(out[:-1]) if i % 4]
    for n in range(pers):
        k = r.choice(hosts[:max(1, len(hosts) // 3)] if n % 2 else hosts)
        p = {"CFBundleIdentifier": k["CFBundleIdentifier"] if r.random() < .95 else r.choice(ids), "IOClass": f"Made{n}", "IOProviderClass": r.choice(classes), "IOProbeScore": n % 5000, "idVendor": 0x5ac, "idProduct": n}
        if n % 7 == 3: p["IOResourceMatch"] = "IOBSD"
        for f in range(filler): p[f"Prop{f}"] = r.choice([f"value {n} {f}", n * 64 + f, {"a": n, "b": f"x{f}"}, bytes([n & 255, f & 255, 7])])
        k.setdefault("IOKitPersonalities", {})[f"Made up {n}"] = p
    return {"_PrelinkInfoDictionary": out, "_PrelinkKCID": bytes(range(16))}
def text(tree, ids="all"):
    o = []; s = Ser(ids); s.go(tree, o); t = "".join(o)
    if ids == "used":
        import re
        t = re.sub(r' ID="(\d+)"', lambda m: m[0] if int(m[1]) in s.used else "", t)
    return t
if __name__ == "__main__":
    a = sys.argv[2:]; k, p, f = (int(x) for x in (a + ["239", "3000", "6"][len(a):])[:3])
    ids = a[3] if len(a) > 3 else "all"; seed = int(a[4]) if len(a) > 4 else 1
    open(sys.argv[1], "wb").write(text(make(k, p, f, seed), ids).encode() + b"\0")
