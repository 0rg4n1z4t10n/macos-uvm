#!/usr/bin/env python3
"""facts.py IMAGES PLACES OUT [BUILD...]: for each restore image or whole update in the list, what it has for a virtual Mac (vma2macosap): the parts, their sizes, the kernel, its drivers, the nodes of the device tree, and which
places of ours are in the kernel. Reads only those parts from Apple's server, runs nothing of them and keeps names and numbers. One line of JSON per build goes to OUT."""
import concurrent.futures, json, pathlib, plistlib, re, struct, subprocess, sys, tempfile, zlib
from images import get

TEXTS = ["rootvp not authenticated after mounting", "CPU halted\n", "-nobsdmgroot", "root-matching", "dt-panic", "avp-sealed-registers", "nvram-proxy-data", "nvram-raw", "has-xart",
         "ean-storage-present", "random-seed", "BNCH", "embedded-panic-log-size", "shared_region_pivot", "vm_compressor", "delay_above_gb", "guest_amx_version", "TrustCache", "osenvironment", "serial",
         "launchd_unsecure_cache", "amfi_get_out_of_my_way", "cs_enforcement_disable", "keepsyms", "lp-sip0", "boot-manifest-hash", "3VVN", "DoNotUseSEP", "enable_sme", "msi-frame-index", "interrupt-base"]
SYMBOLS = ["_storageWrite", "__ZN24AppleVirtualPlatformXART4loadEv", "__ZN24AppleVirtualPlatformXART4saveEv", "_IOSleep", "_os_variant_has_internal_diagnostics", "_arm_vm_init", "_load_static_trust_cache"]

NUMBERS = ["arm-io/pcie/interrupt-base", "arm-io/pcie/ranges", "arm-io/pcie/msi-frame-index", "arm-io/gic/reg", "arm-io/ranges", "arm-io/aes/interrupts"]


class Image:
    def __init__(self, url):
        self.url, self.read = url, 0
        with get(url, "HEAD") as r:
            size = int(r.headers["Content-Length"])
        tail = self.part(size - 70000, 70000)
        i = tail.rfind(b"PK\x05\x06")
        n, at = struct.unpack_from("<2I", tail, i + 12)
        j = tail.rfind(b"PK\x06\x06")
        if j >= 0:
            n, at = struct.unpack_from("<2Q", tail, j + 40)
        d, p, self.files = self.part(at, n), 0, {}
        while d[p:p + 4] == b"PK\x01\x02":
            method, = struct.unpack_from("<H", d, p + 10)
            v = list(struct.unpack_from("<2I", d, p + 20)) + list(struct.unpack_from("<I", d, p + 42))
            nl, xl, cl = struct.unpack_from("<3H", d, p + 28)
            extra, q = d[p + 46 + nl:p + 46 + nl + xl], 0
            while q + 4 <= len(extra):
                k, l = struct.unpack_from("<2H", extra, q)
                if k == 1:
                    big = list(struct.unpack_from("<%dQ" % (l // 8), extra, q + 4))
                    for f in (1, 0, 2):
                        if v[f] == 0xFFFFFFFF and big:
                            v[f] = big.pop(0)
                q += 4 + l
            self.files[d[p + 46:p + 46 + nl].decode("utf-8", "replace")] = (method, *v)
            p += 46 + nl + xl + cl
        self.under = min((n for n in self.files if n.endswith("BuildManifest.plist")), key=len)[:-19]

    def size(self, name):
        return self.files.get(self.under + name, (0, 0, 0))[2]

    def part(self, at, n):
        with get(self.url, headers={"Range": "bytes=%d-%d" % (at, at + n - 1)}) as r:
            b = r.read()
        if len(b) != n:
            raise ValueError("a short answer")
        self.read += n
        return b

    def file(self, name):
        method, packed, size, at = self.files[self.under + name]
        h = self.part(at, 30)
        b = self.part(at + 30 + sum(struct.unpack_from("<2H", h, 26)), packed)
        return zlib.decompress(b, -15) if method == 8 else b


def der(b, p=0):
    tag, n, p = b[p], b[p + 1], p + 2
    if n & 0x80:
        c = n & 0x7F
        n, p = int.from_bytes(b[p:p + c], "big"), p + c
    return tag, b[p:p + n], p + n


def unwrap(b, d, name):
    """An IM4P's content, unpacked, as a file in D."""
    out = pathlib.Path(d, name)
    if b[:1] == b"\x30":
        _, b, _ = der(b)
        p = 0
        for _ in range(3):
            _, v, p = der(b, p)
        _, b, _ = der(b, p)
    if b[:3] == b"bvx":
        pathlib.Path(d, "packed").write_bytes(b)
        subprocess.run(["lzfse", "-decode", "-i", d + "/packed", "-o", str(out)], check=True)
    else:
        out.write_bytes(b)
    return out


def tree(b, numbers):
    """The names in a device tree: node -> its properties' names and lengths. The properties that NUMBERS names, as node/property, are filled in there."""
    out = {}

    def node(p, path):
        n, kids = struct.unpack_from("<2I", b, p)
        p, props, values, name = p + 8, {}, {}, "?"
        for _ in range(n):
            k = b[p:p + 32].split(b"\0")[0].decode("latin-1")
            l = struct.unpack_from("<I", b, p + 32)[0] & 0x7FFFFFFF
            if k == "name":
                name = b[p + 36:p + 36 + l].split(b"\0")[0].decode("latin-1")
            props[k] = l
            values[k] = b[p + 36:p + 36 + l]
            p += 36 + (l + 3 & ~3)
        path = path + "/" + name if path else "/" if path is None else name
        out[path] = props
        for k, v in values.items():
            if path + "/" + k in numbers:
                numbers[path + "/" + k] = list(struct.unpack_from("<%dI" % (len(v) // 4), v))
        for _ in range(kids):
            p = node(p, "" if path == "/" else path)
        return p
    node(0, None)
    return out


def parts(k):
    """The names of what the kernel collection holds, and its own version text."""
    n, = struct.unpack_from("<I", k, 16)
    p, names = 32, []
    for _ in range(n):
        c, s = struct.unpack_from("<2I", k, p)
        if c == 0x80000035:
            o, = struct.unpack_from("<I", k, p + 24)
            names.append(k[p + o:p + s].split(b"\0")[0].decode())
        p += s
    m = re.search(rb"Darwin Kernel Version [^\0]{10,200}", k)
    return names, m[0].decode() if m else "", struct.unpack_from("<I", k, 12)[0]


def look(e, places):
    out = {"version": e["version"], "build": e["build"], "from": "image" if e["url"].endswith(".ipsw") else "update"}
    im = Image(e["url"])
    bm = plistlib.loads(im.file("BuildManifest.plist"))
    kinds = {}
    for i in bm["BuildIdentities"]:
        kinds.setdefault(i["Info"]["DeviceClass"].lower(), []).append(i)
    out["macs"] = sorted(kinds)
    out["kernels"] = sorted({i["Manifest"]["KernelCache"]["Info"]["Path"] for v in kinds.values() for i in v if "KernelCache" in i["Manifest"]})
    virtual = [i for i in kinds.get("vma2macosap", []) if i["Info"].get("RestoreBehavior") == "Erase"] or kinds.get("vma2macosap")
    if not virtual:
        return out
    out["large"] = sorted(([n[len(im.under):], f[2]] for n, f in im.files.items() if f[2] > 100 << 20), key=lambda x: -x[1])[:12]
    man = virtual[0]["Manifest"]
    path = lambda *keys: next((man[k]["Info"]["Path"] for k in keys if k in man and "Path" in man[k].get("Info", {})), None)
    out["parts"] = {k: [v["Info"]["Path"], im.size(v["Info"]["Path"])] for k, v in man.items() if "Path" in v.get("Info", {})}
    with tempfile.TemporaryDirectory() as d:
        k = unwrap(im.file(path("RestoreKernelCache", "KernelCache")), d, "kernel")
        t = unwrap(im.file(path("RestoreDeviceTree", "DeviceTree")), d, "tree")
        c = unwrap(im.file(path("Ap,BaseSystemTrustCache", "RestoreTrustCache", "StaticTrustCache")), d, "trust")
        out["same_kernel"] = path("RestoreKernelCache") == path("KernelCache")
        out["trust"] = list(struct.unpack_from("<I", c.read_bytes(), 0)) + list(struct.unpack_from("<I", c.read_bytes(), 20))
        b = k.read_bytes()
        out["kexts"], out["kernel"], out["filetype"] = parts(b)
        out["texts"] = {x.strip(): x.encode() in b for x in TEXTS}
        out["symbols"] = {x: x.encode() + b"\0" in b for x in SYMBOLS}
        out["numbers"] = dict.fromkeys(NUMBERS)
        out["tree"] = tree(t.read_bytes(), out["numbers"])
        r = subprocess.run([places, k, t, c], capture_output=True, text=True, timeout=300)
        out["places"] = json.loads(r.stdout) if r.returncode == 0 else {"error": "exit %d %s" % (r.returncode, r.stderr[-200:])}
    out["read_mb"] = im.read >> 20
    return out


def safe(e):
    for _ in range(2):
        try:
            return look(e, sys.argv[2])
        except Exception as x:
            err = {"version": e["version"], "build": e["build"], "failed": "%s: %s" % (type(x).__name__, str(x)[:200])}
    return err


images = json.load(open(sys.argv[1]))
only = set(sys.argv[4:])
bad = 0
with open(sys.argv[3], "w") as f, concurrent.futures.ThreadPoolExecutor(3) as pool:
    for r in pool.map(safe, [e for e in images if not only or e["build"] in only]):
        f.write(json.dumps(r) + "\n")
        f.flush()
        p = r.get("places", {})
        bad += "failed" in r
        print(r["version"], r["build"], r.get("failed") or ("no kernel for a virtual Mac; kernels: " + " ".join(r["kernels"]) if "parts" not in r else
              " ".join("%s=%s" % (k, v) for k, v in p.items()) + " trust=%s tree=%d kext=%d line=%s msi=%s" % (r["trust"], len(r["tree"]), len(r["kexts"]), r["numbers"]["arm-io/pcie/interrupt-base"], r["numbers"]["arm-io/pcie/msi-frame-index"])), flush=True)
sys.exit(bad > 0)
