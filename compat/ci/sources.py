#!/usr/bin/env python3
"""Who still serves the builds that Apple's own lists no longer name? Reads lists of full installers and their copies in the
Wayback Machine, old software update catalogs there, and asks Apple and the Wayback Machine for each file by header only.

Everything read here is data: only addresses on Apple's own hosts are taken from it. sources.py pages|catalogs|files|kept-HOST
"""
import html, json, os, plistlib, re, sys, time, urllib.parse
from inventory_api import get

here = os.path.dirname(os.path.abspath(__file__))
# The other lists name their first builds' addresses today, so their copies add nothing.
PAGES = ["how-to-download-macos-catalina-mojave-or-high-sierra-full-installers", "macos-big-sur-full-installer-database-download-directly-from-apple"]
APPLE = re.compile(r"https?://(?:[a-z0-9-]+\.)*(?:cdn-apple|apple)\.com/[^\s\"'<>()\\]+\.(?:pkg|dmg|ipsw|chunklist|sucatalog|dist)\b", re.I)
AGENT = {"User-Agent": "Mozilla/5.0 (installer source check)"}


def fetch(url, tries=4, **more):
    sys.stdout.flush()
    for n in range(tries):
        time.sleep(1.5)
        try:
            with get(url, AGENT, timeout=240, **more) as r:
                return r.read()
        except Exception as e:
            code = getattr(e, "code", None)
            if code in (403, 404, 410) or n == tries - 1:
                print("  no answer:", code or e, url[:160])
                return None
            time.sleep(15 * (n + 1))


def cdx(url, **more):
    q = [("url", url), ("output", "json"), ("fl", "timestamp,original,statuscode,length,digest,mimetype")]
    for k, v in more.items():
        q += [(k, x) for x in (v if isinstance(v, list) else [v])]
    b = fetch("https://web.archive.org/cdx/search/cdx?" + urllib.parse.urlencode(q))
    try:
        return json.loads(b)[1:] if b and b.strip() else []
    except ValueError:
        print("  odd answer:", b[:200])
        return []


def raw(stamp, url):
    return fetch("https://web.archive.org/web/%sid_/%s" % (stamp, url))


def head(url):
    try:
        with get(url, AGENT, method="HEAD") as r:
            return r.status, r.headers.get("Content-Length")
    except Exception as e:
        return getattr(e, "code", str(e)), None


def pages():
    """Apple's addresses on each page and on its copies, with the words in front of them on their first appearance."""
    known = {}
    for name in PAGES:
        url = "https://mrmacintosh.com/%s/" % name
        copies = [("now", None)] + [(r[0], r[1]) for r in cdx(url, collapse="timestamp:5", filter="statuscode:200")]
        print("== %s: %d copies" % (name, len(copies) - 1))
        for stamp, original in copies:
            b = fetch(url) if stamp == "now" else raw(stamp, original)
            text = html.unescape((b or b"").decode("utf-8", "replace"))
            new = 0
            for m in APPLE.finditer(text):
                if m[0] in known:
                    continue
                before = re.sub(r"\s+", " ", re.sub(r"<[^>]*>?", " ", text[max(0, m.start() - 900):m.start()]))
                known[m[0]] = before[-130:]
                new += 1
                if stamp == "now" and "/InstallAssistant.pkg" in m[0]:
                    continue
                print("ADDRESS %s %s | %s" % (stamp, m[0], before[-130:]))
            print("  %s: %d characters, %d new" % (stamp, len(text), new))
    return known


def product(p):
    """Version, build and title that a full installer's description states."""
    for lang in ("English", "en"):
        u = p.get("Distributions", {}).get(lang)
        if not u:
            continue
        b = None
        try:
            with get(u, AGENT) as r:
                b = r.read()
        except Exception:
            old = cdx(u, limit="1", filter="statuscode:200")
            b = raw(old[0][0], old[0][1]) if old else None
        if b:
            t = b.decode("utf-8", "replace")
            pair = dict(re.findall(r"<key>(BUILD|VERSION|macOSProductBuildVersion|macOSProductVersion)</key>\s*<string>([^<]*)<", t))
            return pair or re.findall(r'(?:SU_TITLE"?\s*=\s*"?|<title>)([^"<;]*)', t)[:1], u
    return "?", None


def catalogs(since="2016", until="2020", names=("10.12", "10.13-", "10.13.", "10.13s", "10.13b", "10.14", "10.15", "10.16")):
    """Catalogs copied in some years: each lists a product only while Apple does."""
    seen, digests = set(), set()
    rows = []
    for n in names:
        rows += cdx("swscan.apple.com/content/catalogs/others/index-%s" % n, matchType="prefix", **{"from": since, "to": until}, filter="statuscode:200", collapse="digest")
    rows = sorted({tuple(r) for r in rows if ".sucatalog" in r[1]})
    print("== %d copies of catalogs" % len(rows))
    for stamp, url, _, _, digest, _ in rows:
        if digest in digests:
            continue
        digests.add(digest)
        b = raw(stamp, url)
        try:
            import gzip
            cat = plistlib.loads(gzip.decompress(b) if b[:2] == b"\x1f\x8b" else b)
        except Exception as e:
            print("  unreadable: %s %s" % (stamp, e))
            continue
        for pid, p in cat.get("Products", {}).items():
            files = p.get("Packages", [])
            if pid in seen or not any(re.search(r"InstallESDDmg\.pkg|InstallAssistant\.pkg|InstallAssistantAuto|BaseSystem\.dmg", k["URL"]) for k in files):
                continue
            seen.add(pid)
            what, dist = product(p)
            print("PRODUCT %s %s %s %s" % (stamp, pid, p.get("PostDate"), what))
            print("  Apple today: %s" % (head(next((k["URL"] for k in files if k["URL"].endswith(("BaseSystem.dmg", "InstallESDDmg.pkg"))), files[0]["URL"])),))
            for k in files:
                if not re.search(r"smd|languagedist", k["URL"]):
                    print("  FILE %s %s%s" % (k["URL"], k.get("Size"), " with integrity data" if k.get("IntegrityDataURL") else ""))


def files():
    want = json.load(open(os.path.join(here, "..", "sources.json")))
    for build, urls in want.items():
        for u in urls:
            old = [r for r in cdx(u) if r[2] in ("200", "-", "206")]
            print("FILE %s %s Apple %s | Wayback %s" % (build, u, head(u), [(r[0], r[2], r[3], r[5]) for r in old][:4]))


def kept(host):
    """Files of full systems that the Wayback Machine holds itself, whatever their build."""
    for part in ("installesd", "installassistant", "basesystem", "installmacosx", "installos"):
        rows = cdx(host, matchType="host" if "/" not in host else "prefix", filter=["urlkey:.*%s.*" % part, "statuscode:200"], collapse="urlkey", limit="2000")
        print("== %s %s: %d" % (host, part, len(rows)))
        for r in rows:
            print("KEPT %s %s %s %s" % (r[0], r[3], r[5], r[1]))


def catalina():
    catalogs("201910", "202005", ("10.15",))


def heads():
    """What Apple still serves of the folders in compat/folders.txt."""
    for base in open(os.path.join(here, "..", "folders.txt")).read().split():
        print("HEAD %s %s" % (base, [(n, head(base + n)) for n in ("BaseSystem.dmg", "BaseSystem.chunklist", "InstallESDDmg.pkg", "InstallAssistantAuto.pkg")]))


if __name__ == "__main__":
  for what in sys.argv[1:]:
    kept(what[5:]) if what.startswith("kept-") else globals()[what]()
