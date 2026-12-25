#!/usr/bin/env python3
"""catalog.py MAJOR: every public version of a major macOS release (11 to 26) whose whole update Apple serves, checked.

The addresses come from The Apple Wiki's lists (one page for each version), and only Apple's own update server counts. A whole update has
9 GB or more; the others need an older version. support-check.sh reads the recovery system out of each, checks Apple's signature on its
chunk list, and says version, build, size and SHA-256. Prints an ENTRY line for each, for compat/recoveries.json. Nothing is kept."""
import html, json, os, re, subprocess, sys, time, urllib.parse, urllib.request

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
seen = set()
for name in names or ["OTA_Updates/Mac/%s.x" % major]:
    text = index if name.endswith(".x") else page(name)
    urls = [u for u in dict.fromkeys(re.findall(r"https?://updates\.cdn-apple\.com/[^\s\"'<>|]+/com_apple_MobileAsset_MacSoftwareUpdate/[0-9a-f]+\.zip", text)) if u not in seen]
    whole = 0
    for url in urls:
        seen.add(url)
        url = re.sub("^http:", "https:", url)
        try:
            with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as r:
                size = int(r.headers["Content-Length"])
        except OSError as e:
            print("GONE %s %s %s" % (name.rsplit("/", 1)[1], url, e), flush=True)
            continue
        if size < 9 << 30:
            continue
        whole += 1
        out = subprocess.run([os.path.join(here, "support-check.sh"), url], capture_output=True, text=True)
        found = re.search(r"macOS (\S+) (\S+), (\d+) bytes, sha256 ([0-9a-f]{64})", out.stdout)
        if found and "Apple's signature on the chunk list good" in out.stdout:
            v, b, n, sha = found.groups()
            print("ENTRY " + json.dumps({"version": v, "build": b, "sha256": sha, "size": int(n), "update": url}), flush=True)
        else:
            print("FAILED %s %s: %s" % (name.rsplit("/", 1)[1], url, (out.stdout + out.stderr)[-600:]), flush=True)
    print("%s: %d addresses, %d whole" % (name.rsplit("/", 1)[1], len(urls), whole), flush=True)
