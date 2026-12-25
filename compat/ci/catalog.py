#!/usr/bin/env python3
"""catalog.py MAJOR: every public version of a major macOS release (11 to 26) whose whole update Apple serves, checked.

The addresses come from The Apple Wiki's lists (one page for each version), and only Apple's own update server counts. A whole update has
9 GB or more; the others need an older version. support-check.sh reads the recovery system out of each, checks Apple's signature on its
chunk list, and says version, build, size and SHA-256. Prints an ENTRY line for each, for compat/recoveries.json. Nothing is kept."""
import concurrent.futures, html, json, os, re, subprocess, sys, threading, time, urllib.parse, urllib.request

here, major = os.path.dirname(os.path.abspath(__file__)), sys.argv[1]
wiki = "https://theapplewiki.com/wiki/"


def page(name):
    for attempt in range(6):
        try:
            with urllib.request.urlopen(urllib.request.Request(wiki + name, headers={"User-Agent": "Mozilla/5.0 (macOS version list)"}), timeout=60) as r:
                return html.unescape(r.read().decode("utf-8", "replace"))
        except OSError as e:
            print("  %s: %s" % (name, e), flush=True)
            time.sleep(10 * (attempt + 1))
    return ""


index = page("OTA_Updates/Mac/%s.x" % major)
names = sorted(set(urllib.parse.unquote(n) for n in re.findall(r'href="/wiki/(OTA_Updates/Mac/%s[0-9.]*)"' % re.escape(major), index)),
               key=lambda n: [int(x) for x in re.findall(r"\d+", n.rsplit("/", 1)[1])])
names = [n for n in names if re.fullmatch(r"\d+(\.\d+)*", n.rsplit("/", 1)[1])]
print("%d pages: %s" % (len(names), " ".join(n.rsplit("/", 1)[1] for n in names)), flush=True)
def whole(address):
    """Its size if it is a whole update with a recovery system for Intel: many of 15 and 26 are for one model of Mac with Apple silicon."""
    url = re.sub("^http:", "https:", address)
    try:
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as r:
            if int(r.headers["Content-Length"]) < 9 << 30:
                return
    except OSError as e:
        return print("GONE %s %s" % (url, e), flush=True)
    listed = subprocess.run([sys.executable, os.path.join(here, "base-from-zip.py"), url], capture_output=True, text=True)
    if listed.stdout.startswith("recovery system: ") and (int(major) < 12 or "x86_64BaseSystem" in listed.stdout):
        return url
    if "no recovery system in this zip" not in listed.stderr and not listed.stdout:
        print("FAILED %s: %s" % (url, listed.stderr[-300:]), flush=True)


def check(url):
    out = subprocess.run([os.path.join(here, "support-check.sh"), url], capture_output=True, text=True, env=dict(os.environ, WORK="/mnt/w%d" % threading.get_ident()))
    found = re.search(r"macOS (\S+) (\S+), (\d+) bytes, sha256 ([0-9a-f]{64})", out.stdout)
    if found and "Apple's signature on the chunk list good" in out.stdout:
        v, b, n, sha = found.groups()
        print("ENTRY " + json.dumps({"version": v, "build": b, "sha256": sha, "size": int(n), "update": url}), flush=True)
    else:
        print("FAILED %s: %s" % (url, (out.stdout + out.stderr)[-600:]), flush=True)


seen = {}
with concurrent.futures.ThreadPoolExecutor(8) as many, concurrent.futures.ThreadPoolExecutor(3) as few:
    names = names or ["OTA_Updates/Mac/%s.x" % major]
    for name, text in zip(names, many.map(lambda n: index if n.endswith(".x") else page(n), names)):
        for u in re.findall(r"https?://updates\.cdn-apple\.com/[^\s\"'<>|]+/com_apple_MobileAsset_MacSoftwareUpdate/[0-9a-f]+\.zip", text):
            seen.setdefault(u, name.rsplit("/", 1)[1])
    print("%d addresses" % len(seen), flush=True)
    good = [u for u in many.map(whole, seen) if u]
    print("%d whole ones for Intel" % len(good), flush=True)
    list(few.map(check, good))
