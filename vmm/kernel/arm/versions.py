#!/usr/bin/env python3
"""versions.py CHECK [BUILD...]: for each restore image from macOS 12 on whose kernel can run in a VM, what our rules leave out of its list of drivers. CHECK is the boot test's
test_shorten, which also does its tests with that kernel. Prints names, sizes and counts; keeps nothing."""
import collections
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import tempfile
import urllib.request

from drivers import dicts, text_of
from get_kernel import parts

LISTS = ["https://api.ipsw.me/v4/device/%s?type=ipsw" % d for d in ("VirtualMac2,1", "MacBookAir10,1", "Mac17,2")]


def images():
    found = {}
    for url in LISTS:
        with urllib.request.urlopen(urllib.request.Request(url, headers={"User-Agent": "Mozilla/5.0"}), timeout=60) as r:
            for f in json.load(r)["firmwares"]:
                found.setdefault(f["buildid"], (f["version"], f["buildid"], f["url"]))
    return sorted((f for f in found.values() if not f[0].startswith("11.")), key=lambda f: ([int(n) for n in f[0].split(".")], len(f[1]), f[1]))


def descriptions(text):
    """(driver, what it waits for, name) of each description in the list."""
    top, _ = dicts(text, re.search(rb"<dict[^>]*>", text).end())
    array = [t for t in top if t[0] == "_PrelinkInfoDictionary"][0]
    p, drivers, out = text.index(b"<dict", array[2]), 0, collections.Counter()
    while text[p:p + 5] == b"<dict":
        got, p = dicts(text, text.index(b">", p) + 1)
        drivers += 1
        d = {n: (n, a, b, c) for n, a, b, c in got}
        driver = text_of(text, d.get("CFBundleIdentifier"))
        own = d.get("IOKitPersonalities")
        if own and text[own[1]:own[1] + 5] == b"<dict" and text[own[2] - 2:own[2]] != b"/>":
            for name, a, b, c in dicts(text, own[2])[0]:
                inner = {x[0]: x for x in dicts(text, b)[0]}
                out[driver, text_of(text, inner.get("IOProviderClass")), name] += c - a
        while text[p:p + 1] in (b" ", b"\t", b"\n"):
            p += 1
    return drivers, out


def nodes(tree):
    return sorted({m.decode() for m in re.findall(rb"[A-Za-z0-9,._-]*(?:usb|xhci|bluetooth|spi-kbd|topcase|multi-touch)[A-Za-z0-9,._-]*", tree, re.I)})


def look(f):
    version, build, url = f
    try:
        got = parts(url)
        if not got:
            return f, "no kernel for a VM", None
        with tempfile.TemporaryDirectory() as d:
            paths = [os.path.join(d, n) for n in ("kernel", "tree", "list", "short")]
            for path, data in zip(paths, got[:2]):
                open(path, "wb").write(data)
            r = subprocess.run([sys.argv[1], *paths], capture_output=True, text=True, timeout=600)
            if r.returncode:
                return f, "FAILED: status %d %s" % (r.returncode, (r.stderr or r.stdout)[:1800].strip()), None
            before, after = (descriptions(open(p, "rb").read().rstrip(b"\0")) for p in paths[2:])
    except Exception as e:
        return f, "FAILED: %s: %s" % (type(e).__name__, str(e)[:200]), None
    return f, "%s; %d drivers before, %d after; %d descriptions, %d left out; in the tree: %s" % (
        r.stdout.strip().replace("\n", "; "), before[0], after[0], len(before[1]), len(before[1]) - len(after[1]), ", ".join(nodes(got[1])) or "no USB, Bluetooth or keyboard"), (before[1], after[1])


def main():
    todo = [f for f in images() if len(sys.argv) < 3 or f[1] in sys.argv[2:]]
    print(len(todo), "images")
    out, kept, bad = {}, {}, 0
    with concurrent.futures.ThreadPoolExecutor(3) as pool:
        for (version, build, _), words, lists in pool.map(look, todo):
            print(version, build, words, flush=True)
            bad += words.startswith("FAILED")
            major = int(version.split(".")[0])
            if lists:
                for (driver, waits, name), size in lists[0].items():
                    into = kept if (driver, waits, name) in lists[1] else out
                    e = into.setdefault(waits if into is kept else (driver, waits), [set(), set(), 0])
                    e[0].add(major), e[1].add(name if into is out else driver)
                    e[2] = max(e[2], size)
    span = lambda s: "%d" % min(s) if len(s) == 1 else "%d-%d" % (min(s), max(s)) if len(s) == max(s) - min(s) + 1 else ",".join(map(str, sorted(s)))
    print("== left out: driver, what it waits for, versions, descriptions")
    for (driver, waits), (majors, names, size) in sorted(out.items()):
        print(driver, waits, span(majors), len(names))
    print("== kept: what they wait for, versions, drivers")
    for waits, (majors, drivers, size) in sorted(kept.items()):
        print(waits, span(majors), len(drivers), " ".join(sorted(d.replace("com.apple.", "") for d in drivers)[:4]))
    sys.exit(bad > 0)


if __name__ == "__main__":
    main()
