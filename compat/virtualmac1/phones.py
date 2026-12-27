#!/usr/bin/env python3
"""phones.py LIST BUILD[:PRODUCT]...: which names of virtual machines stand in the manifest, device trees and kernel of an iPhone's, iPad's, Apple TV's or Vision's restore image."""
import json, plistlib, re, sys
from image import Image
from names_re import names
from parts import im4p, tree

NAME = re.compile(r"vma\d|vmac\d|vmapple|virtualmac|avpb|avpsep|vphone|vresearch|iphone99|computemodule", re.I)
WORDS = re.compile(rb"[ -~]{0,120}?(?:vmapple|VMAPPLE|hv_vmm|VirtualMac|iPhone99|VPHONE|vphone|VRESEARCH|vresearch|AppleVirtualPlatform|ParavirtualizedGPU|AppleParavirt|AppleVirtIO|AppleVPKeyStore|AppleVPIOP|hypervisor-vm|Virtual Machine)[ -~]{0,120}")
BUNDLE = re.compile(rb"com\.apple\.[A-Za-z.]{0,60}?(?:[Vv]irt|VP|AVP|vmapple|[Pp]aravirt|[Hh]ypervisor)[A-Za-z0-9.]{0,80}")

every = json.load(open(sys.argv[1]))
for want in sys.argv[2:]:
    build, _, product = want.partition(":")
    for e in every:
        if e["build"] != build or product and not any(d.startswith(product) for d in e.get("devices", [])):
            continue
        print("##", e["version"], build, e.get("devices"), flush=True)
        try:
            im = Image(e["url"])
            n = len(im.under)
            print("files", sorted(f[n:] for f in im.files if NAME.search(f[n:]))[:40])
            m = im.file("BuildManifest.plist")
            print("manifest", sorted({t.decode() for t in re.findall(rb"[\w,./-]*(?:%s)[\w,./-]*" % NAME.pattern.encode(), m, re.I)})[:40])
            boards = {(i["Info"]["DeviceClass"], i.get("ApChipID"), i.get("ApBoardID")): i["Manifest"].get("KernelCache", {}).get("Info", {}).get("Path") for i in plistlib.loads(m)["BuildIdentities"]}
            print("boards", sorted(boards))
            for path in sorted(set(boards.values()) - {None})[:1]:
                d, tag = im4p(im.file(path))
                print("kernel", path, tag[:120], len(d), sorted({x.decode() for x in re.findall(rb"Darwin Kernel Version[ -~]*", d)})[:1])
                print("drivers", sorted({x.decode() for x in BUNDLE.findall(d)}))
                print("words", sorted({x.decode().strip()[:160] for x in WORDS.findall(d)})[:60])
            print("read", im.read >> 20, "MB", flush=True)
        except Exception as x:
            print("error", repr(x)[:200], flush=True)
