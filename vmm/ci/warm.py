#!/usr/bin/env python3
"""The list for pid1.c's warm(), from what resident -l says of each file: warm.py FILE=LIST... > warm
Ranges with less than 32 KB between them become one. A library cache's last range, its signature, is needed first.
Our own programs are taken whole, so the list still fits after a change of them."""
import sys

ETC = "/System/Library/Templates/Data/private/etc/"
VARIANT = "/System/Library/CoreServices/"
LOCALE = "/usr/share/locale/en_US.UTF-8/LC_"
# Looked up by dyld, libSystem, process 1 and the shell, in this order (vmm/guest/ktrace.c shows them).
NAMES = ["/System/Library/dyld/dyld_shared_cache_x86_64.01", "/System/Cryptexes/OS/usr/lib", "/usr/lib/libSystem.B.dylib", "/usr/local/uvm/Info.plist",
         VARIANT + "AppleInternalVariant.plist", VARIANT + "AppleFactoryVariant.plist", VARIANT + "DarwinVariant.plist", "/System/Library/BaseSystem",
         ETC + "localtime", ETC + "rc.cdrom", ETC + "resolv.conf", ETC + "ssh/crypto.conf", ETC + "ssh/ssh_host_key", ETC + "ssh/sshd_config.d",
         "/System/Library/Templates/Data/private/var/select/sh", "/bin/Info.plist", LOCALE + "CTYPE"]
SMALL = [ETC + "group", ETC + "hosts", ETC + "master.passwd", ETC + "passwd", ETC + "shells", LOCALE + "COLLATE", LOCALE + "MONETARY",
         LOCALE + "NUMERIC", LOCALE + "TIME", LOCALE + "MESSAGES/LC_MESSAGES"]

for name in NAMES:
    print("?" + name)

for arg in sys.argv[1:]:
    path, name = arg.split("=", 1)
    if path.startswith("/usr/local/uvm/"):
        print(path)
        print(0, 1024)
        continue
    ranges = []
    for line in open(name):
        start, size = map(int, line.split())
        if ranges and start - ranges[-1][1] < 32:
            ranges[-1][1] = start + size
        else:
            ranges.append([start, start + size])
    if "dyld_shared_cache" in path:
        ranges.insert(0, ranges.pop())
    if ranges:
        print(path)
        for start, end in ranges:
            print(start, end - start)
for path in SMALL:
    print(path)
    print(0, 64)
