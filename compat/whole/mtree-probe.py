#!/usr/bin/env python3
"""mtree-probe.py VERSION: the update's lists of all files (mtree) and what of Apple's signs them. Prints names, sizes, the form of a few lines and which hashes agree."""
import concurrent.futures, hashlib, importlib.util, os, re, sys, zipfile

here = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("cache", os.path.join(here, "..", "ci", "library-cache.py"))
cache = importlib.util.module_from_spec(spec); spec.loader.exec_module(cache)
sys.path.insert(0, os.path.join(here, "..", "ci"))
from wholeupdate import entry

remote = cache.Remote(entry(sys.argv[1])["update"])
z = zipfile.ZipFile(remote)
names = [n for n in z.namelist() if re.search(r"mtree|root_hash|x86legacyap\.im4m|digest", n) and not re.search(r"\bj\d+", n)]
manifests = {}
for n in names:
    size = z.getinfo(n).file_size
    print("%12d %s" % (size, n))
    if n.endswith(".im4m") and size:
        b = z.read(n)
        try:
            body = cache.by_apple(b)
            manifests[n] = body
            print("             signed by Apple; objects %s" % " ".join(sorted(set(re.findall(rb"\x16\x04([a-z]{4}|[A-Z]{4})", body)), key=body.find).__iter__().__class__.__name__ and [x.decode() for x in dict.fromkeys(re.findall(rb"\x16\x04(\w{4})", body))]))
        except Exception as e:
            print("             %s: %s" % (type(e).__name__, e))
for n in names:
    size = z.getinfo(n).file_size
    if size == 0 or size > 120 << 20 or n.endswith(".im4m"):
        continue
    b = b"".join(cache.contents(z, remote, n))
    forms = {"file": b}
    if b[:1] == b"\x30":
        try:
            _, at, end = cache.der(b)
            parts = cache.inside(b, at, end)
            print("%s: im4p %r, %d bytes in it" % (n, parts[1][2:] + b" " + parts[2][2:10], len(parts[3])))
            tag, at, end = cache.der(parts[3])
            forms["payload"] = b[len(b) - 0:] or parts[3][at:end]
        except Exception as e:
            print(n, type(e).__name__, e)
    for form, x in forms.items():
        for kind in ("sha384", "sha256", "sha1"):
            h = hashlib.new(kind, x).digest()
            for m, body in manifests.items():
                if h in body:
                    print("%s of %s's %s is in %s, after %r" % (kind, n, form, m, re.findall(rb"\x16\x04(\w{4})", body[:body.find(h)])[-3:]))
    text = forms.get("payload", b)
    print("%s: starts %r" % (n, text[:700]))
    lines = text[:1 << 26].split(b"\n")
    for want in (b"./usr/bin/zsh", b"zsh", b"libSystem.B.dylib", b"BootKernelExtensions.kc", b"sudo"):
        hit = next((l for l in lines if want in l.split(b" ")[0]), None)
        if hit:
            print("   line %r" % hit[:400])
