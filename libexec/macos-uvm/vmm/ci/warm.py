#!/usr/bin/env python3
"""The list for pid1.c's warm(), from what resident -u says of each file: warm.py FILE=LIST... [! FILE=LIST...] > warm
What follows ! is as it was after a name was looked up; what's new there goes to the list's second part.
Ranges with up to 16 KB between them become one. A library cache's last range, its signature, is needed first.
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

def parts(name):
    return [tuple(map(int, line.split())) for line in open(name)]


def merged(them):
    ranges = []
    for start, size in them:
        if ranges and start - ranges[-1][1] <= 16:
            ranges[-1][1] = start + size
        else:
            ranges.append([start, start + size])
    return ranges


def show(path, ranges):
    if ranges:
        print(path)
        for start, end in ranges:
            print(start, end - start)


args = sys.argv[1:]
first, later = (args[:args.index("!")], args[args.index("!") + 1:]) if "!" in args else (args, [])
before = {}

if any("x86_64h" in arg for arg in args):
    NAMES[0] = NAMES[0].replace("x86_64.", "x86_64h.")
for name in NAMES:
    print("?" + name)
for arg in first:
    path, name = arg.split("=", 1)
    if path.startswith("/usr/local/uvm/"):
        print(path)
        print(0, 1024)
        continue
    before[path] = {page for start, size in parts(name) for page in range(start, start + size, 4)}
    ranges = merged(parts(name))
    if "dyld_shared_cache" in path:
        ranges.insert(0, ranges.pop())
    show(path, ranges)
for path in SMALL:
    print(path)
    print(0, 64)
if later:
    print("!")
for arg in later:
    path, name = arg.split("=", 1)
    new = {page for start, size in parts(name) for page in range(start, start + size, 4)} - before.get(path, set())
    show(path, merged((page, 4) for page in sorted(new)))
