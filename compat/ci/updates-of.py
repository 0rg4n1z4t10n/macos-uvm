#!/usr/bin/env python3
"""updates-of.py VERSION...: the whole updates of macOS versions on Apple's server, also those without Intel: version and build as the update says them itself, and
the library cache images in it. The addresses come from The Apple Wiki's lists; only Apple's own update server counts."""
import concurrent.futures, html, plistlib, re, sys, time, urllib.request

from wholeupdate import opened


def page(name):
    for attempt in range(6):
        try:
            with urllib.request.urlopen(urllib.request.Request("https://theapplewiki.com/wiki/" + name, headers={"User-Agent": "Mozilla/5.0 (macOS version list)"}), timeout=60) as r:
                return html.unescape(r.read().decode("utf-8", "replace"))
        except OSError as e:
            print("  %s: %s" % (name, e), flush=True)
            time.sleep(10 * (attempt + 1))
    return ""


def look(url):
    try:
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as r:
            size = int(r.headers["Content-Length"])
        if size < 9 << 30:
            return None
        z = opened(url)
        i = plistlib.loads(z.read("Info.plist")).get("MobileAssetProperties", {})
        images = [(n.rsplit("-", 1)[1], z.getinfo(n).file_size) for n in z.namelist() if "image_patches/cryptex-system-" in n]
        return i.get("OSVersion"), i.get("Build"), size, images, url, i.get("PrerequisiteBuild", ""), len(i.get("SupportedDeviceModels", []))
    except (OSError, KeyError, ValueError) as e:
        return "?", "?", 0, [], url, str(e)[:100], 0


for version in sys.argv[1:]:
    text = page("OTA_Updates/Mac/" + version) or page("OTA_Updates/Mac/%s.x" % version.split(".")[0])
    urls = list(dict.fromkeys(re.sub("^http:", "https:", u) for u in re.findall(r"https?://updates\.cdn-apple\.com/[^\s\"'<>|]+/com_apple_MobileAsset_MacSoftwareUpdate/[0-9a-f]+\.zip", text)))
    print("%s: %d addresses" % (version, len(urls)), flush=True)
    with concurrent.futures.ThreadPoolExecutor(12) as pool:
        found = [x for x in pool.map(look, urls) if x]
    for x in sorted(found, key=lambda x: (x[0] or "", x[1] or "", -x[6], x[2])):
        print("  %s %s, %.2f GB, %s, needs %r, %d models: %s" % (x[0], x[1], x[2] / 1e9, ", ".join("%s %.2f GB" % (a, n / 1e9) for a, n in x[3]) or "no image", x[5], x[6], x[4]))
