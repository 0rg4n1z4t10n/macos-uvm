#!/usr/bin/env python3
"""Is a package at an address Apple's own and whole? pkgcheck.py URL[,URL...] [all | save NAME FILE]

Reads the package's table of contents and signature, not the package: the signature covers the table, the table
holds a checksum of every file in it. Checks the signature up to Apple's root certificate and the size against the
table. With "all" it reads the whole package once and checks every file. Nothing is kept,
but with "save" the file NAME in it goes to FILE. Several addresses are the same package: each is tried in turn.
"""
import base64, hashlib, os, struct, subprocess, sys, tempfile, time, urllib.request, zlib
import xml.etree.ElementTree as ET

ROOT = "b0b1730ecbc7ff4505142c49f1295e6eda6bcaed7e2c68c5be91b5a11001f024"  # Apple Root CA, SHA-256
urls, everything = sys.argv[1].split(","), len(sys.argv) > 2
save = sys.argv[3:5] if sys.argv[2:3] == ["save"] else None
openssl = next((p for p in ("/usr/local/opt/openssl@3/bin/openssl", "/opt/homebrew/opt/openssl@3/bin/openssl") if os.path.exists(p)), "openssl")


class Stream:
    """The package from its first byte on, in one read; goes on from where it was when the connection ends."""

    def __init__(self):
        self.at, self.r, self.total, self.tries, self.turn = 0, None, 0, 0, 0

    def open(self):
        url = urls[self.turn % len(urls)]
        q = urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0 (installer source check)", **({"Range": "bytes=%d-" % self.at} if self.at else {})})
        self.r = urllib.request.urlopen(q, timeout=300)
        if self.r.status == 200:
            self.total = int(self.r.headers.get("Content-Length") or 0)
            left = self.at
            while left:
                b = self.r.read(min(1 << 20, left))
                if not b:
                    raise OSError("ended while skipping")
                left -= len(b)

    def read(self, size):
        out = b""
        while len(out) < size:
            try:
                if self.r is None:
                    self.open()
                b = self.r.read(min(1 << 20, size - len(out)))
                if not b:
                    raise OSError("ended at %d" % self.at)
                out += b
                self.at += len(b)
                self.tries = 0
            except Exception as e:
                self.r = None
                self.tries += 1
                self.turn += 1
                print("  again at %d: %s" % (self.at, e), flush=True)
                if self.tries > 25:
                    sys.exit("PKG ends at %d of %d bytes" % (self.at, self.total))
                time.sleep(min(20 * self.tries, 90))
        return out


start = time.time()
stream = Stream()
magic, head, _, packed, size, kind = struct.unpack(">4sHHQQI", stream.read(28))
if magic != b"xar!":
    sys.exit("PKG not a package")
stream.read(head - 28)
table = stream.read(packed)
toc = ET.fromstring(zlib.decompress(table)).find("toc")
heap = head + packed
style = toc.find("checksum").get("style").replace("-", "")
digest = hashlib.new(style, table).digest()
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
first = stream.read(min(o for o, l, *_ in entries))  # the table's checksum and the signatures
at, n = int(toc.find("checksum/offset").text), int(toc.find("checksum/size").text)
same = first[at:at + n] == digest
s = toc.find("signature")
chain = [base64.b64decode(c.text) for c in s.iter() if c.tag.endswith("X509Certificate")]
at, n = int(s.findtext("offset")), int(s.findtext("size"))
with tempfile.TemporaryDirectory() as d:
    f = lambda x: os.path.join(d, x)
    for i, c in enumerate(chain):
        subprocess.run([openssl, "x509", "-inform", "DER", "-out", f("%d.pem" % i)], input=c, check=True)
    open(f("sig"), "wb").write(first[at:at + n])
    open(f("digest"), "wb").write(digest)
    open(f("key"), "wb").write(subprocess.run([openssl, "x509", "-in", f("0.pem"), "-pubkey", "-noout"], stdout=subprocess.PIPE, check=True).stdout)
    signed = subprocess.run([openssl, "pkeyutl", "-verify", "-pubin", "-inkey", f("key"), "-sigfile", f("sig"), "-in", f("digest"), "-pkeyopt", "digest:" + style], stdout=subprocess.PIPE, stderr=subprocess.STDOUT).returncode == 0
    if len(chain) > 2:
        open(f("mid"), "wb").write(b"".join(open(f("%d.pem" % i), "rb").read() for i in range(1, len(chain) - 1)))
    up = subprocess.run([openssl, "verify", "-no_check_time", "-ignore_critical", "-CAfile", f("%d.pem" % (len(chain) - 1))] + (["-untrusted", f("mid")] if len(chain) > 2 else []) + [f("0.pem")], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    who = subprocess.run([openssl, "x509", "-in", f("0.pem"), "-noout", "-subject"], stdout=subprocess.PIPE, universal_newlines=True).stdout.strip()
apple = up.returncode == 0 and hashlib.sha256(chain[-1]).hexdigest() == ROOT
print("PKG %s" % urls[stream.turn % len(urls)])
print("PKG table's checksum %s, signature %s, chain to Apple's root %s, %s" % ("good" if same else "WRONG", "good" if signed else "WRONG", "good" if apple else "WRONG " + up.stdout.strip()[-200:], who))
total = stream.total
whole = 0 <= total - end <= 1 << 16  # a notarization ticket may follow
print("PKG %d bytes there, %d by the table: %s" % (total, end, "whole" if whole else "DIFFERENT"), flush=True)
good = same and signed and apple and whole
for o, l, how, want, p in sorted(set(entries)) if everything else ():
    if heap + o < stream.at:
        print("PKG   %s: shares its bytes with the file before" % p)
        continue
    stream.read(heap + o - stream.at)
    h, left = hashlib.new(how.replace("-", "")), l
    out = open(save[1], "wb") if save and p == "/" + save[0] else None
    while left:
        b = stream.read(min(1 << 20, left))
        h.update(b)
        left -= len(b)
        if out:
            out.write(b)
    if out:
        out.close()
    ok = h.hexdigest() == want
    good &= ok
    print("PKG   %s, %d bytes: %s" % (p, l, "good" if ok else "WRONG"), flush=True)
print("PKG %s after %d s" % ("every byte read" if everything else "contents not read", time.time() - start))
if save and not (os.path.exists(save[1]) and good):
    good = False
print("PKG result: %s" % ("good" if good else "NOT GOOD"))
sys.exit(not good)
