#!/usr/bin/env python3
"""Which macOS is in these folders of Apple's download server, and does it still serve them? which-build.py < FOLDERS"""
import re, sys
from sources import cdx, head, raw
from inventory_api import get

for base in sys.stdin.read().split():
    print("== " + base)
    for name in ("InstallInfo.plist", "InstallAssistantAuto.smd", "BaseSystem.dmg", "InstallESDDmg.pkg", "InstallAssistantAuto.pkg", "OSInstall.mpkg"):
        status, size = head(base + name)
        old = [r for r in cdx(base + name) if r[2] == "200"]
        print("%s: Apple %s %s, Wayback %s" % (name, status, size, [(r[0], r[3]) for r in old][:3]))
        if name.endswith((".plist", ".smd")):
            text = get(base + name).read() if status == 200 else raw(old[0][0], old[0][1]) if old else b""
            for m in re.findall(rb"<key>([^<]*(?:ersion|uild|OSI)[^<]*)</key>\s*<string>([^<]*)<", text or b""):
                print("   %s = %s" % (m[0].decode(), m[1].decode()))
    sys.stdout.flush()
