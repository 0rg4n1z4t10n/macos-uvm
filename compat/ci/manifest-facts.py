#!/usr/bin/env python3
"""manifest-facts.py VERSION|ADDRESS: who signed the manifests (im4m) in Apple's whole update, for the trust cache of the library cache's image: names in the
certificates and the hashes of their keys."""
import hashlib, re, subprocess, sys

from wholeupdate import entry, opened


def der(b, at=0):
    """(tag, start of the value, end) of the element at AT."""
    tag, at = b[at], at + 1
    if tag & 31 == 31:
        while True:
            tag, at = tag << 8 | b[at], at + 1
            if not b[at - 1] & 128:
                break
    n, at = b[at], at + 1
    if n & 128:
        k = n & 127
        n, at = int.from_bytes(b[at:at + k], "big"), at + k
    return tag, at, at + n


def parts(b, start, end):
    while start < end:
        tag, at, stop = der(b, start)
        yield tag, start, at, stop
        start = stop


z = opened(sys.argv[1] if sys.argv[1].startswith("https:") else entry(sys.argv[1])["update"])
names = [n for n in z.namelist() if re.search(r"Manifests/Boot/(Firmware/[^/]*trustcache|restore/cryptex1/apticket)\.[^/]*im4m$", n)]
print("%d manifests for trust caches, for %s" % (len(names), " ".join(sorted({n.rsplit(".", 2)[1] for n in names}))[:600]))
lists = {n: z.read(n) for n in z.namelist() if re.search(r"^AssetData/boot/Firmware/[^/]*trustcache$", n)}
seen = set()
for n in names:
    b = z.read(n)
    _, at, end = der(b)
    top = list(parts(b, at, end))
    certificates = [b[s:e] for t, s, a, e in parts(b, top[4][2], top[4][3])]
    key = tuple(hashlib.sha256(c).hexdigest() for c in certificates)
    digests = ["%s %s" % (a, c.rsplit("/", 1)[1]) for c, p in lists.items() for a in ("sha256", "sha384") if hashlib.new(a, p).digest() in b]
    print("%s: tags %s, %d bytes of signature, lists whose hash is in it: %s" % (n.split("Manifests/")[1], ["%x" % t[0] for t in top], top[3][3] - top[3][2], digests))
    if key not in seen:
        seen.add(key)
        for c in certificates:
            print("   ", hashlib.sha256(c).hexdigest(), subprocess.run(["openssl", "x509", "-inform", "DER", "-noout", "-subject", "-issuer", "-dates"], input=c, capture_output=True).stdout.decode().replace("\n", " "))
