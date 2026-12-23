#!/usr/bin/env python3
"""List what Apple itself serves today for each Intel macOS version.

Asks Apple's recovery service (the one Macs use for Internet Recovery), the
software update catalogs and Apple's support pages. Downloads nothing large.
"""
import json, os, plistlib, random, re, sys, urllib.request

UA = {"User-Agent": "InternetRecovery/1.0"}


def get(url, headers=None, data=None, method=None, timeout=60):
    req = urllib.request.Request(url, headers=headers or {"User-Agent": "Mozilla/5.0"}, data=data, method=method)
    return urllib.request.urlopen(req, timeout=timeout)


def session():
    with get("http://osrecovery.apple.com/", UA) as r:
        for v in r.headers.get_all("Set-Cookie") or []:
            for c in v.split("; "):
                if c.startswith("session="):
                    return c
    raise SystemExit("no session from osrecovery.apple.com")


def recovery(bid, mlb="0" * 17, os_type="default", what="RecoveryImage"):
    hx = lambda n: "".join(random.choices("0123456789ABCDEF", k=n))
    post = {"cid": hx(16), "sn": mlb, "bid": bid, "k": hx(64), "fg": hx(64)}
    if what == "RecoveryImage":
        post["os"] = os_type
    h = dict(UA, Cookie=session(), **{"Content-Type": "text/plain"})
    body = "\n".join("%s=%s" % kv for kv in post.items()).encode()
    with get("http://osrecovery.apple.com/InstallationPayload/" + what, h, body) as r:
        return dict(l.split(": ", 1) for l in r.read().decode().splitlines() if ": " in l)


def head(url, headers=None):
    try:
        with get(url, headers, method="HEAD") as r:
            return "%s bytes, %s" % (r.headers.get("Content-Length"), r.headers.get("Last-Modified"))
    except Exception as e:
        return "ERR %s" % e


here = os.path.dirname(os.path.abspath(__file__))
versions = json.load(open(os.path.join(here, "..", "versions.json")))
print("== recovery service")
for v in versions:
    for r in v.get("recovery", []):
        for what in ("RecoveryImage", "OSInstaller"):
            if what == "OSInstaller" and v["darwin"] > 16:
                continue
            try:
                i = recovery(r["board"], r.get("mlb", "0" * 17), r.get("os", "default"), what)
                url = i.get("AU", "")
                print(v["version"], what, r["board"], i.get("AP"), url, head(url, dict(UA, Cookie="AssetToken=" + i.get("AT", ""))))
            except Exception as e:
                print(v["version"], what, r["board"], "ERR", e)

print("== software update catalogs")
base = "https://swscan.apple.com/content/catalogs/"
cats = ["index.sucatalog", "index-1.sucatalog",
        "others/index-leopard.merged-1.sucatalog",
        "others/index-leopard-snowleopard.merged-1.sucatalog",
        "others/index-lion-snowleopard-leopard.merged-1.sucatalog",
        "others/index-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog",
        "others/index-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog",
        "others/index-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog",
        "others/index-26-15-14-13-12-10.16-10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1.sucatalog"]
seen = set()
for c in cats:
    try:
        cat = plistlib.loads(get(base + c).read())
    except Exception as e:
        print(c, "ERR", e)
        continue
    print("--", c, len(cat["Products"]), "products")
    for pid, p in cat["Products"].items():
        names = [os.path.basename(k["URL"]) for k in p.get("Packages", [])]
        full = [n for n in names if re.search(r"InstallAssistant.pkg|InstallESD|BaseSystem.dmg|MacOSXUpdCombo|OSXUpdCombo|MacOSXServ.*Combo", n)]
        if not full or pid in seen:
            continue
        seen.add(pid)
        size = sum(k.get("Size", 0) for k in p["Packages"])
        title = ""
        dist = p.get("Distributions", {}).get("English") or p.get("Distributions", {}).get("en")
        if dist:
            try:
                t = get(dist).read().decode("utf-8", "replace")
                title = " ".join(re.findall(r"<title>([^<]*)</title>", t)[:1] + re.findall(r"<key>(?:VERSION|BUILD)</key>\s*<string>([^<]*)", t))
            except Exception as e:
                title = "dist ERR %s" % e
        print(pid, p.get("PostDate"), "%.2f GB" % (size / 1e9), title, "|", ", ".join(full[:3]),
              "|", next(k["URL"] for k in p["Packages"] if os.path.basename(k["URL"]) == full[0]))

print("== support pages")
for u in ["https://support.apple.com/en-us/102662", "https://support.apple.com/en-us/106396",
          "https://support.apple.com/kb/DL2077", "https://support.apple.com/kb/DL2076",
          "https://support.apple.com/kb/DL170", "https://support.apple.com/kb/DL171", "https://support.apple.com/kb/DL866",
          "https://support.apple.com/kb/DL827", "https://support.apple.com/kb/DL1399", "https://support.apple.com/kb/DL1048"]:
    try:
        with get(u) as r:
            t = r.read().decode("utf-8", "replace")
            title = re.search(r"<title>([^<]*)", t)
            print(u, "->", r.geturl(), "|", title and title.group(1).strip())
            for l in sorted(set(re.findall(r"https?://[^\s\"'<>\\]+\.(?:dmg|pkg)", t) + re.findall(r"https?://support\.apple\.com/downloads/[^\s\"'<>\\]+", t))):
                print("   ", l, head(l))
    except Exception as e:
        print(u, "ERR", e)
