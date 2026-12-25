#!/usr/bin/env python3
"""toggles-check.py WORK BUILD...: which of the fast start's changes find their place in each macOS version, on Linux, without running anything of Apple's.

Fetches each build's recovery system from Apple (compat/recoveries.json), checks its SHA-256, takes the kernel and the library cache out of it, and lets the VMM's own
loader (kcload, WORK/kcload), netkey.py and hostfs make each change by itself. A line per build goes to standard output: RESULT {"build": …, "NAME": "fits…"|"no…"}.
With FUNCTIONS="name name" it prints the numbers in those functions instead. WORK/vmm is a checkout of the VMM. compat/ci/toggles.sh prepares both. Nothing of Apple's is printed but names, sizes and counts."""
import json, mmap, os, re, shutil, struct, subprocess, sys, time

here = os.path.dirname(os.path.abspath(__file__))
work = os.path.abspath(sys.argv[1])
vmm = work + "/vmm/vmm"
CLASSES = "IOUSB*,IOHIDInterface,IOBluetooth*,AppleHSBluetooth*,IOThunderbolt*"
PRODUCT = {
    "UVM_VMM_FRESH_MEMORY": "1", "UVM_VMM_PAGE_CHUNK": "1", "UVM_VMM_PAGES_LATER": "5000", "UVM_VMM_PAGES_PRIORITY": "20", "UVM_VMM_FAST_IPI": "1",
    "UVM_VMM_SET": "vm_page_bucket_count=131072,preheat_min_bytes=32768:262144", "UVM_VMM_CLOCK_LATER": "1", "UVM_VMM_KEEP_KLD": "1", "UVM_VMM_FRESH_PANIC": "1",
    "UVM_VMM_WHOLE_NEST": "1", "UVM_VMM_LINKEDIT": "0", "UVM_VMM_TRIM": "1", "UVM_VMM_DROP_CLASSES": CLASSES, "UVM_VMM_KEXTS": vmm + "/kernel/sets/product.txt",
    "UVM_VMM_COMMPAGE": "1", "UVM_VMM_CACHE_LATER": "1", "UVM_VMM_NOT_LOADED": "com.apple.nke.applicationfirewall",
}
# The names of vmm/bench/bench.py's pieces, where it has one: settings, and what the loader says when the change is made.
IN_MEMORY = {
    "fresh": ({"UVM_VMM_FRESH_MEMORY": "1"}, r"found 1 times, taken out"),
    "chunk": ({"UVM_VMM_PAGE_CHUNK": "1"}, r"now 16 MB"),
    "pages-later": ({"UVM_VMM_PAGES_LATER": "5000", "UVM_VMM_PAGES_PRIORITY": "20"}, r"are freed 5000 ms later"),
    "fast-ipi": ({"UVM_VMM_FAST_IPI": "1"}, r"found 1 times, taken out"),
    "set-buckets": ({"UVM_VMM_SET": "vm_page_bucket_count=131072"}, r"vm_page_bucket_count = "),
    "set-preheat": ({"UVM_VMM_SET": "preheat_min_bytes=32768:262144"}, r"preheat_min_bytes = "),
    "clock": ({"UVM_VMM_CLOCK_LATER": "1"}, r"driver taken out"),
    "kld": ({"UVM_VMM_KEEP_KLD": "1"}, r"[1-9]\d* KB of the kernel's start stay"),
    "panic": ({"UVM_VMM_FRESH_PANIC": "1"}, r"in [1-9]\d* places"),
    "nest": ({"UVM_VMM_WHOLE_NEST": "1"}, r": [1-9]\d* times"),
    "keepsyms": ({"UVM_VMM_LINKEDIT": "0"}, r"no __LINKEDIT in memory"),
    "trim": ({"UVM_VMM_TRIM": "1", "UVM_VMM_DROP_CLASSES": CLASSES}, r"kext list \d+ bytes"),
    "kexts": ({"UVM_VMM_TRIM": "1", "UVM_VMM_KEXTS": PRODUCT["UVM_VMM_KEXTS"]}, r"[1-9]\d* kexts left out"),
    "commpage": ({"UVM_VMM_COMMPAGE": "1"}, r"gets its first write before"),
    "parts": ({"UVM_VMM_CACHE_LATER": "1"}, None),
    "firewall": ({"UVM_VMM_NOT_LOADED": "com.apple.nke.applicationfirewall"}, r"isn't loaded at the start"),
    "lazy-timer": ({"UVM_VMM_LAZY_TIMER": "1"}, r"only set when"),
    "product": (PRODUCT, None),
}
ARGUMENTS = ("serial", "delay_above_gb", "max_valid_dma_addr", "keepsyms", "nbuf", "lq_nslots", "mbuf_pool", "amfi_get_out_of_my_way")
SYSCTLS = {"nbuf-raise": b"maxnbuf", "wire-limit": b"global_user_wire_limit"}
DRIVERS = {"virtio-disk": rb"\0AppleVirtIOStorageDevice\0|\0AppleVirtIOBlockStorageDevice\0", "virtio-net": rb"\0AppleVirtIONetwork\0|\0AppleVirtIONetworkDevice\0", "vsock": rb"\0IOVirtIOSocket\0|\0AppleVirtIOSocket\0|\0virtio_vsock",
           "virtio-fs": rb"\0AppleVirtIOFS[^\0]*\0|\0com\.apple\.filesystems\.virtiofs"}


def said(run):
    lines = [l.replace("kcboot: ", "").strip() for l in run.stderr.decode("utf-8", "replace").splitlines() if l.strip() and "kernel collection at" not in l]
    return "; ".join(re.sub(r"(the 16 bytes before the call:).*", r"\1 others", l) for l in lines)


def whole(*command, **more):
    return subprocess.run(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, **more).returncode == 0


def fetch(row, d):
    dmg = d + "/base.dmg"
    if "update" in row:
        subprocess.run([sys.executable, "-I", here + "/base-from-zip.py", row["update"], dmg], check=True, stdout=subprocess.DEVNULL)
    else:
        subprocess.run([sys.executable, here + "/fetch.py", "--board", row["board"], "--mlb", row["mlb"], "--os", row["os"], "-", d], check=True, stdout=subprocess.DEVNULL)
        os.rename(d + "/recovery.dmg", dmg)
    is_ = subprocess.run(["sha256sum", dmg], capture_output=True, text=True, check=True).stdout.split()[0]
    if is_ != row["sha256"]:
        raise ValueError("Apple's file isn't the one in the list")
    if not whole("dmg2img", "-s", dmg, d + "/raw") or not os.path.exists(d + "/raw"):
        whole("7z", "x", "-y", "-o" + d + "/alt", dmg)
        os.rename(max((os.path.join(p, f) for p, _, fs in os.walk(d + "/alt") for f in fs), key=os.path.getsize), d + "/raw")
    os.unlink(dmg)
    whole("7z", "x", "-y", "-o" + d + "/out", d + "/raw")
    os.unlink(d + "/raw")
    for _ in range(2):
        if any("sbin" in names for _, names, _ in os.walk(d + "/out")):
            break
        for p, _, fs in list(os.walk(d + "/out")):
            for f in fs:
                if re.search(r"\.(hfs|hfsx|apfs|dmg|img)$", f):
                    whole("7z", "x", "-y", "-o%s/%s.d" % (p, f), "%s/%s" % (p, f))
                    os.unlink("%s/%s" % (p, f))
    subprocess.run(["chmod", "-R", "u+rwX", d + "/out"])
    root = min((p for p, names, _ in os.walk(d + "/out") if "sbin" in names and not p.endswith("/usr")), key=len)
    return root


def look(row, d):
    out = {"version": row["version"], "build": row["build"]}
    root = fetch(row, d)
    kernel = subprocess.run([sys.executable, "-I", here + "/find-kernel.py", root], capture_output=True, text=True, check=True).stdout.strip()
    subprocess.run([sys.executable, "-I", vmm + "/tools/unpack-kernel.py", kernel, d + "/kernel"], check=True, stdout=subprocess.DEVNULL)
    with open(d + "/kernel", "rb") as f:
        k = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
    found = re.search(rb"Darwin Kernel Version ([^:]*):[^;]*; root:(xnu-[^/\s]*)", k)
    out["darwin"], out["xnu"] = (x.decode() for x in found.groups()) if found else ("?", "?")
    out["collection"] = struct.unpack_from("<I", k, 12)[0] == 12
    off = {n: "0" for n in ("UVM_VMM_CACHE_LATER", "UVM_VMM_COMMPAGE")}

    def load(settings):
        env = {**os.environ, **off, **settings}
        arguments = "serial=0" + ("" if settings.get("UVM_VMM_LINKEDIT") == "0" else " keepsyms=1")
        with open(d + "/registers", "wb") as r:
            return subprocess.run([work + "/kcload", d + "/kernel", "media=11111111-2222-3333-4444-555555555555", arguments, d + "/memory"], env=env, stdout=r, stderr=subprocess.PIPE)

    plain = load({})
    good = plain.returncode == 0 and whole(sys.executable, "-I", vmm + "/hv/tests/kcload_check.py", d + "/kernel", d + "/memory", d + "/registers")
    out["loads"] = "fits" if good else "no: " + (said(plain) or "the memory isn't as in the file")
    os.rename(d + "/memory", d + "/plain")
    for name, (settings, mark) in IN_MEMORY.items():
        r = load(settings)
        text = said(r)
        same = whole("cmp", "-s", d + "/plain", d + "/memory")
        if r.returncode:
            out[name] = "no: the loader ended with %d: %s" % (r.returncode, text[-300:])
        elif name == "product":
            out[name] = text
        elif name == "parts":
            out[name] = ("fits" if "hold" not in text and "wait" not in text and "stays on" not in text and not same else "no") + (": " + text if text else "")
        else:
            out[name] = ("fits" if re.search(mark, text) and not same else "no") + ": " + (text or "nothing said")
        if name in ("trim", "kexts", "firewall") and out[name].startswith("fits"):
            r = subprocess.run([sys.executable, "-I", here + "/prelink-list.py", d + "/kernel", d + "/memory"], capture_output=True, text=True)
            if r.returncode if name != "kexts" else ", 0 references to nothing" not in r.stdout:
                out[name] = "no: the driver list is broken: " + (r.stdout + r.stderr)[-200:]
    for name in ARGUMENTS:
        out["arg " + name] = "known" if re.search(rb"\0" + name.encode() + rb"\0", k) else "unknown"
    for name, text in SYSCTLS.items():
        out[name] = "known" if k.find(text + b"\0") >= 0 else "unknown"
    for name, text in DRIVERS.items():
        out[name] = "there" if re.search(text, k) else "missing"
    shutil.copy(d + "/kernel", d + "/changed")
    r = subprocess.run([sys.executable, "-I", vmm + "/guest/netkey.py", d + "/changed", "com.apple.security.uvm-names-network-interfaces"], capture_output=True, text=True)
    out["netkey"] = ("fits" if r.returncode == 0 else "no") + ": " + ((r.stdout + r.stderr).strip().splitlines() or [""])[-1].replace(d + "/", "")[:200]
    out["entitlement asked for"] = k.find(b"com.apple.networking.ionetworkstack.user-client\0") >= 0

    caches = [os.path.join(root, c) for c in ("System/Library/dyld", "private/var/db/dyld", "System/Cryptexes/OS/System/Library/dyld") if os.path.isdir(os.path.join(root, c))]
    caches = [c for c in caches if any(f.startswith("dyld_shared_cache_x86_64") and not f.endswith(".map") and os.path.getsize(c + "/" + f) > 1 << 20 for f in os.listdir(c))]
    out["cache"] = " ".join("%s:%d" % (f, os.path.getsize(caches[0] + "/" + f)) for f in sorted(os.listdir(caches[0])) if f.startswith("dyld_shared_cache_x86_64") and not f.endswith(".map")) if caches else "none"
    if caches:
        for name, env in (("hashes", {"CACHE_HASHES": "code", "LIBNETWORK": "1"}), ("lookups", {"CACHE_HASHES": "code"}), ("parts-cache", {"CACHE_HASHES": "later", "LIBNETWORK": "1"})):
            with open(d + "/spec", "w") as f:
                f.write("dir\t/c\ncache\t%s\t/c\n" % caches[0])
            r = subprocess.run([work + "/hostfs", "map", d + "/spec", d + "/map"], env={**os.environ, **env}, capture_output=True, text=True)
            text = "; ".join(l.replace("hostfs: ", "").strip() for l in r.stderr.splitlines())
            wrong = r.returncode or re.search(r"keeps its signature|as it is|isn't|can't", text)
            out[name] = ("no: " if wrong or name == "lookups" and "don't load libnetwork" not in text else "fits: ") + text.replace(d, "")[:300]
    k.close()
    return out


def numbers(row, d, functions):
    """The numbers that a few functions of the kernel load into registers: what a change could look for in versions where it finds nothing."""
    root = fetch(row, d)
    kernel = subprocess.run([sys.executable, "-I", here + "/find-kernel.py", root], capture_output=True, text=True, check=True).stdout.strip()
    subprocess.run([sys.executable, "-I", vmm + "/tools/unpack-kernel.py", kernel, d + "/kernel"], check=True, stdout=subprocess.DEVNULL)
    with open(d + "/kernel", "rb") as f:
        k = f.read()

    def commands(h):
        at = h + 32
        for _ in range(struct.unpack_from("<I", k, h + 16)[0]):
            cmd, size = struct.unpack_from("<2I", k, at)
            yield cmd, at
            at += size

    name = lambda at: k[at:k.index(b"\0", at)].decode("latin1")
    h = next((struct.unpack_from("<Q", k, at + 16)[0] for cmd, at in commands(0) if cmd == 0x80000035 and name(at + struct.unpack_from("<I", k, at + 24)[0]) == "com.apple.kernel"), 0)
    symbols, segments = {}, []
    for cmd, at in commands(h):
        if cmd == 2:
            so, n, sto, _ = struct.unpack_from("<4I", k, at + 8)
            for i in range(n):
                x, t, _, _, v = struct.unpack_from("<IBBHQ", k, so + 16 * i)
                if t & 0xEE == 0xE:
                    symbols[name(sto + x)] = v
        elif cmd == 0x19:
            segments.append(struct.unpack_from("<4Q", k, at + 24))
    order, out = sorted(set(symbols.values())), {"version": row["version"], "build": row["build"]}
    for f in functions:
        if "_" + f not in symbols:
            out[f] = None
            continue
        a = symbols["_" + f]
        end = min([v for v in order if v > a] + [a + 0x4000])
        va, _, fo, _ = next(s for s in segments if s[0] <= a < s[0] + s[1])
        code = k[fo + a - va:fo + end - va]
        out[f] = sorted({"%s %#x" % (m.group(1).hex(), int.from_bytes(m.group(2), "little")) for m in re.finditer(rb"(?=(\xb9|\xba|\xbe|\x41\xb8|\x41\xb9|[\x48\x49][\xb8-\xbf])(.{4}(?:(?<=[\x48\x49][\xb8-\xbf]....).{4})?))", code, re.S)
                         if int.from_bytes(m.group(2), "little") >= 0x40})[:60]
    return out


rows = {r["build"]: r for r in json.load(open(here + "/../recoveries.json"))["recoveries"]}
functions = os.environ.get("FUNCTIONS", "").split()
bad = 0
for build in sys.argv[2:]:
    d = work + "/now"
    for attempt in range(3):
        shutil.rmtree(d, ignore_errors=True)
        os.makedirs(d)
        start = time.time()
        try:
            r = look(rows[build], d) if not functions else numbers(rows[build], d, functions)
            r["seconds"] = round(time.time() - start)
            print("RESULT " + json.dumps(r), flush=True)
            break
        except (OSError, ValueError, subprocess.CalledProcessError, StopIteration) as e:
            print("%s: %s" % (build, str(e)[:300]), flush=True)
            time.sleep(5)
    else:
        bad += 1
shutil.rmtree(work + "/now", ignore_errors=True)
sys.exit(bad and "%d builds without a result" % bad)
