#!/usr/bin/env python3
"""mtree-probe.py VERSION: the text of Apple's signed list of files: a few of its lines, and which words it uses."""
import collections, importlib.util, os, re, sys, zipfile

here = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, here)
spec = importlib.util.spec_from_file_location("whole", os.path.join(here, "whole-macos.py"))
whole = importlib.util.module_from_spec(spec); spec.loader.exec_module(whole)
from signed_list import signed_list

remote = whole.cache.Remote(whole.address(sys.argv[1]))
name, b = signed_list(whole.cache, zipfile.ZipFile(remote), remote)
at = 0
while at < len(b):
    size = int.from_bytes(b[at + 4:at + 6], "little")
    h, blobs = whole.header(b[at + 6:at + size])
    at += size
    n = sum(s for _, s in blobs)
    print("entry %r, %d bytes, begins %r" % (h.get("PAT"), n, b[at:at + 96]))
    if h.get("PAT") == "mtree.txt":
        text = b[at:at + n]
    at += n
z = zipfile.ZipFile(remote)
for i in z.infolist():
    if re.search(r"bom|digest|manifest|\.plist$|sig|hash|receipt", i.filename, re.I) and "Manifests/Boot" not in i.filename and "SFR" not in i.filename:
        print("%12d %s" % (i.file_size, i.filename))
lines = text.split(b"\n")
print("%s: %s, %d lines" % (sys.argv[1], name, len(lines)))
for l in lines[:14] + [b"..."] + lines[-4:]:
    print(repr(l[:420]))
shown = 0
for i, l in enumerate(lines):
    if re.search(rb"(^|[ /])(zsh|sudo|libSystem\.B\.dylib|BootKernelExtensions\.kc|vi|dyld_shared_cache_x86_64h|A\\s|\S*\\\d+\S*)( |$)", l) and shown < 14:
        shown += 1
        print(i, repr(l[:420]))
words = collections.Counter(w.split(b"=")[0] for l in lines for w in l.split() if b"=" in w)
print(words.most_common(30))
print("types", collections.Counter(re.findall(rb"type=(\w+)", text)).most_common())
