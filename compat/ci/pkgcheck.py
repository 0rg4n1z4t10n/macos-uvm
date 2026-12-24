#!/usr/bin/env python3
"""Is a package at an address Apple's own and whole? pkgcheck.py URL [all]

Reads the package's table of contents and signature, not the package: the signature covers the table, the table
holds a checksum of every file in it. Checks the signature up to Apple's root certificate, the size against the
table, and the checksum of the small files. With "all" it reads the whole package once and checks every file.
Nothing is kept.
"""
import base64, hashlib, os, struct, subprocess, sys, tempfile, time, urllib.request, zlib
import xml.etree.ElementTree as ET

ROOT = "b0b1730ecbc7ff4505142c49f1295e6eda6bcaed7e2c68c5be91b5a11001f024"  # Apple Root CA, SHA-256
url, everything = sys.argv[1], "all" in sys.argv[2:]


def read(at, size):
    for n in range(5):
        try:
            q = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (installer source check)", "Range": "bytes=%d-%d" % (at, at + size - 1)})
            r = urllib.request.urlopen(q, timeout=180)
            if r.status != 206 and at:
                sys.exit("PKG no ranges at this address (status %d)" % r.status)
            return r
        except Exception as e:
            print("  again:", e, flush=True)
            time.sleep(20 * (n + 1))
    sys.exit("PKG no answer")


r = read(0, 28)
total = int((r.headers.get("Content-Range") or "/0").split("/")[1] or 0)
magic, head, _, packed, size, kind = struct.unpack(">4sHHQQI", r.read(28))
if magic != b"xar!":
    sys.exit("PKG not a package")
table = read(head, packed).read(packed)
toc = ET.fromstring(zlib.decompress(table)).find("toc")
heap = head + packed
style = toc.find("checksum").get("style").replace("-", "")
digest = hashlib.new(style, table).digest()
at, n = int(toc.find("checksum/offset").text), int(toc.find("checksum/size").text)
same = read(heap + at, n).read(n) == digest
entries = []


def walk(node, path):
    for f in node.findall("file"):
        p = path + "/" + f.findtext("name")
        d = f.find("data")
        if d is not None:
            c = d.find("archived-checksum")
            entries.append((int(d.findtext("offset")), int(d.findtext("length")), c.get("style"), c.text, p))
        walk(f, p)


walk(toc, "")
end = heap + max(o + l for o, l, *_ in entries)
s = toc.find("signature")
chain = [base64.b64decode(c.text) for c in s.iter() if c.tag.endswith("X509Certificate")]
at, n = int(s.findtext("offset")), int(s.findtext("size"))
with tempfile.TemporaryDirectory() as d:
    f = lambda x: os.path.join(d, x)
    for i, c in enumerate(chain):
        subprocess.run(["openssl", "x509", "-inform", "DER", "-out", f("%d.pem" % i)], input=c, check=True)
    open(f("sig"), "wb").write(read(heap + at, n).read(n))
    open(f("digest"), "wb").write(digest)
    open(f("key"), "wb").write(subprocess.run(["openssl", "x509", "-in", f("0.pem"), "-pubkey", "-noout"], stdout=subprocess.PIPE, check=True).stdout)
    signed = subprocess.run(["openssl", "pkeyutl", "-verify", "-pubin", "-inkey", f("key"), "-sigfile", f("sig"), "-in", f("digest"), "-pkeyopt", "digest:" + style], stdout=subprocess.PIPE, stderr=subprocess.STDOUT).returncode == 0
    if len(chain) > 2:
        open(f("mid"), "wb").write(b"".join(open(f("%d.pem" % i), "rb").read() for i in range(1, len(chain) - 1)))
    up = subprocess.run(["openssl", "verify", "-no_check_time", "-ignore_critical", "-CAfile", f("%d.pem" % (len(chain) - 1))] + (["-untrusted", f("mid")] if len(chain) > 2 else []) + [f("0.pem")], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    who = subprocess.run(["openssl", "x509", "-in", f("0.pem"), "-noout", "-subject"], stdout=subprocess.PIPE, universal_newlines=True).stdout.strip()
apple = up.returncode == 0 and hashlib.sha256(chain[-1]).hexdigest() == ROOT
print("PKG %s" % url)
print("PKG table's checksum %s, signature %s, chain to Apple's root %s, %s" % ("good" if same else "WRONG", "good" if signed else "WRONG", "good" if apple else "WRONG " + up.stdout.strip()[-200:], who))
print("PKG %d bytes there, %d by the table: %s" % (total, end, "whole" if total == end else "DIFFERENT"))
good = same and signed and apple and total == end
for o, l, how, want, p in sorted(entries):
    if l > 64 << 20 and not everything:
        print("PKG   %s, %d bytes, %s %s: not read" % (p, l, how, want))
        continue
    h, done, stream = hashlib.new(how.replace("-", "")), 0, None
    while done < l:
        stream = stream or read(heap + o + done, l - done)
        try:
            b = stream.read(min(1 << 20, l - done))
        except Exception:
            b = b""
        if not b:
            stream = None
            continue
        h.update(b)
        done += len(b)
    ok = h.hexdigest() == want
    good &= ok
    print("PKG   %s, %d bytes: %s" % (p, l, "good" if ok else "WRONG"), flush=True)
print("PKG result: %s" % ("good" if good else "NOT GOOD"))
sys.exit(not good)
