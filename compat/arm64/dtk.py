#!/usr/bin/env python3
"""dtk.py IMAGES OUT: macOS 11's kernels for real Macs with Apple silicon, the Developer Transition Kit's (j273) beside the M1's (mac13g) and macOS 12's for a virtual Mac. From Apple's restore images on Apple's server.
Keeps names and numbers only: what each identity is, which drivers each kernel holds and which devices of the tree they take, how often each system register and Apple's own instructions stand in the code. Runs nothing."""
import collections, json, pathlib, plistlib, re, struct, sys, tempfile
from facts import tree, unwrap
from image import Image

WANTED = [("11.0.1", ["j273aap", "j273ap", "t485ap", "j274ap"]), ("11.2.3", ["j273aap", "j274ap"]), ("12.0.1", ["vma2macosap"])]


def segments(k):
    """Every program in the collection with its code: name, [(offset, size)]."""
    def load(at):
        n, = struct.unpack_from("<I", k, at + 16)
        p = at + 32
        for _ in range(n):
            c, s = struct.unpack_from("<2I", k, p)
            yield c, p, s
            p += s
    parts = [(k[p + struct.unpack_from("<I", k, p + 24)[0]:p + s].split(b"\0")[0].decode(), struct.unpack_from("<Q", k, p + 16)[0]) for c, p, s in load(0) if c == 0x80000035]
    for name, at in parts or [("kernel", 0)]:
        code = []
        for c, p, s in load(at):
            if c == 0x19 and struct.unpack_from("<I", k, p + 60)[0] & 4:
                code.append((k[p + 8:p + 24].rstrip(b"\0").decode(), *struct.unpack_from("<2Q", k, p + 40)))
        yield name, code


def instructions(k, code):
    regs, own = collections.Counter(), collections.Counter()
    for segment, off, size in code:
        for (w,) in struct.iter_unpack("<I", k[off:off + size // 4 * 4]):
            top = w & 0xFFF00000
            if top in (0xD5100000, 0xD5300000):
                regs["%s S%d_%d_C%d_C%d_%d" % ("write" if top == 0xD5100000 else "read", 2 + (w >> 19 & 1), w >> 16 & 7, w >> 12 & 15, w >> 8 & 15, w >> 5 & 7)] += 1
            elif w & 0xFFFF0000 == 0x00200000 and w >> 10 & 0x3F:
                own["%08x" % (w & (0xFFFFFFE0 if w & 0xFFFFFC00 == 0x00201400 else 0xFFFFFC00))] += 1
            elif w & 0xFFE0001F in (0xD4000002, 0xD4000003):
                own["hvc" if w & 3 == 2 else "smc"] += 1
            elif w == 0xD69F03E0:
                own["eret"] += 1
    return {"registers": dict(regs), "own": dict(own)}


def matches(k):
    """For each driver, the names of devices that its descriptions wait for."""
    i = k.find(b"<dict>", k.find(b"__PRELINK_INFO") and k.find(b"_PrelinkInfoDictionary") - 200)
    j = k.find(b"\0", i)
    text = k[i:j].decode("utf-8", "replace")
    out = {}
    for m in re.finditer(r"<key>IONameMatch</key>\s*(<array[^>]*>.*?</array>|<string[^>]*>[^<]*</string>|<string[^>]*IDREF[^>]*/>|<reference[^>]*/>)", text, re.S):
        before = text.rfind("<key>CFBundleIdentifier</key>", 0, m.start())
        name = re.search(r"<string[^>]*>([^<]*)</string>", text[before:before + 300])
        out.setdefault(name[1] if name else "?", set()).update(re.findall(r"<string[^>]*>([^<]*)</string>", m[1]))
    return {a: sorted(b) for a, b in out.items()}, len(text)


out = {}
images = json.load(open(sys.argv[1]))
for version, boards in WANTED:
    im = Image(next(e["url"] for e in images if e["version"] == version))
    done = {}
    for i in plistlib.loads(im.file("BuildManifest.plist"))["BuildIdentities"]:
        board = i["Info"]["DeviceClass"].lower()
        if board not in boards or board in done:
            continue
        man = i["Manifest"]
        kernel, t = man["KernelCache"]["Info"]["Path"], man["DeviceTree"]["Info"]["Path"]
        f = {"identity": {a: i.get(a) for a in ("ApBoardID", "ApChipID", "ApSecurityDomain", "Ap,ProductType", "Ap,Target", "Ap,OSLongVersion")}, "info": {a: str(i["Info"].get(a)) for a in ("Variant", "RestoreBehavior", "DeviceClass", "MinimumSystemPartition")},
             "kernel": kernel, "tree": t, "parts": sorted(man), "base": man.get("BaseSystem", {}).get("Info", {}).get("Path")}
        with tempfile.TemporaryDirectory() as d:
            raw = unwrap(im.file(t), d, "t").read_bytes()
            nodes = {}

            def walk(p, path):
                n, kids = struct.unpack_from("<2I", raw, p)
                p, props = p + 8, {}
                for _ in range(n):
                    key = raw[p:p + 32].split(b"\0")[0].decode("latin-1")
                    l = struct.unpack_from("<I", raw, p + 32)[0] & 0x7FFFFFFF
                    props[key] = raw[p + 36:p + 36 + l]
                    p += 36 + (l + 3 & ~3)
                path += "/" + props.get("name", b"?").split(b"\0")[0].decode("latin-1")
                nodes[path] = {"compatible": [x.decode("latin-1") for x in props.get("compatible", b"").split(b"\0") if x], "type": props.get("device_type", b"").rstrip(b"\0").decode("latin-1"), "properties": sorted(props),
                               "reg": [hex(x) for x in struct.unpack_from("<%dQ" % (len(props.get("reg", b"")) // 8), props.get("reg", b""))][:8]}
                for _ in range(kids):
                    p = walk(p, path)
                return p
            walk(0, "")
            f["nodes"] = nodes
            same = next((b for b, x in done.items() if x["kernel"] == kernel), None)
            if same:
                f["same kernel as"] = same
            else:
                k = unwrap(im.file(kernel), d, "k").read_bytes()
                f["size"] = len(k)
                f["darwin"] = re.search(rb"Darwin Kernel Version [^\0]{10,200}", k)[0].decode()
                programs = dict(segments(k))
                f["programs"] = {n: sum(s for _, _, s in c) for n, c in programs.items()}
                f["matches"], f["list"] = matches(k)
                f["code"] = {"kernel": instructions(k, programs.get("com.apple.kernel") or programs["kernel"]), "all": instructions(k, [x for c in programs.values() for x in c])}
                f["texts"] = {x: x.encode() in k for x in ("virtio", "VirtIO", "rootdevice", "rd=", "md%d", "-nobsdmgroot", "EL2", "GIC", "aic,1", "aic,2", "apple-uart", "samsung", "uart-1,samsung", "DoNotUseSEP", "dockchannel", "pl011", "PL011", "ppl", "ctrr", "KTRR", "amcc", "APRR", "PPL")}
        done[board] = f
        print(version, board, f["identity"], kernel, f.get("size"), f.get("darwin", "")[:110], "nodes", len(nodes), "programs", len(f.get("programs", [])), flush=True)
    out[version] = done
pathlib.Path(sys.argv[2], "dtk.json").write_text(json.dumps(out, indent=1))
