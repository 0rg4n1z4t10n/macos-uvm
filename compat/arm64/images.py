#!/usr/bin/env python3
"""images.py [OUT]: the restore images for Apple silicon that Apple's server still has, from macOS 11 to the newest.
Others only tell the addresses: the list at mrmacintosh.com, ipsw.me's for a virtual Mac and the first Macs, and Apple's own list as the Wayback Machine kept it over the years.
An address counts when Apple's server answers for it; nothing is taken from anywhere else."""
import concurrent.futures, json, pathlib, re, sys, time, urllib.parse, urllib.request

ADDRESS = re.compile(r"https?://updates\.cdn-apple\.com/[\w./%-]+?/UniversalMac_([\d.]+)_(\w+)_Restore\.ipsw")
UA = {"User-Agent": "Mozilla/5.0"}


def get(url, method=None, headers=None, tries=3, wait=3):
    for i in range(tries):
        try:
            return urllib.request.urlopen(urllib.request.Request(url, headers=dict(UA, **(headers or {})), method=method), timeout=40)
        except urllib.error.HTTPError as e:
            if e.code in (403, 404):
                raise
            err = e
        except OSError as e:
            err = e
        time.sleep(wait * (i + 1))
    raise err


def pages():
    yield "mrmacintosh.com", ["https://mrmacintosh.com/apple-silicon-m1-full-macos-restore-ipsw-firmware-files-database/"]
    yield "ipsw.me", ["https://api.ipsw.me/v4/device/%s?type=ipsw" % d for d in ("VirtualMac2,1", "MacBookAir10,1", "Mac14,2", "Mac15,3", "Mac16,1", "Mac17,2")]
    apple = "mesu.apple.com/assets/macos/com_apple_macOSIPSW/com_apple_macOSIPSW.xml"
    q = urllib.parse.urlencode({"url": apple, "output": "json", "fl": "timestamp", "collapse": "timestamp:6", "filter": "statuscode:200"})
    try:
        stamps = [r[0] for r in json.load(get("https://web.archive.org/cdx/search/cdx?" + q))[1:]]
    except (OSError, ValueError) as e:
        print("Wayback Machine:", e)
        stamps = []
    yield "Apple's list", ["https://" + apple] + ["https://web.archive.org/web/%sid_/https://%s" % (s, apple) for s in stamps]


def answers(url):
    try:
        with get(url, "HEAD") as r:
            return int(r.headers["Content-Length"]), r.headers.get("Last-Modified", "")
    except OSError as e:
        return None, str(getattr(e, "code", e))


def text_of(url):
    try:
        return get(url).read().decode("utf-8", "replace").replace("\\/", "/")
    except OSError as e:
        print("%s: %s" % (url[:120], e))
        return ""


if __name__ == "__main__":
    found = {}
    pool = concurrent.futures.ThreadPoolExecutor(3)
    for who, urls in pages():
        n = set()
        for text in pool.map(text_of, urls):
            for m in ADDRESS.finditer(text):
                found.setdefault(m[2], {"version": m[1], "urls": []})
                url = m[0].replace("http:", "https:")
                if url not in found[m[2]]["urls"]:
                    found[m[2]]["urls"].append(url)
                n.add(m[2])
        print("%s: %d pages, %d builds" % (who, len(urls), len(n)), flush=True)
    for a in json.load(open(pathlib.Path(__file__).parent.parent / "releases.json"))["addresses"]:
        if a["kind"] == "ipsw":
            e = found.setdefault(a["build"], {"version": a["version"], "urls": []})
            if a["url"] not in e["urls"]:
                e["urls"].append(a["url"])
    key = lambda b: ([int(x) for x in found[b]["version"].split(".")], len(b), b)
    out = []
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        todo = [(b, u) for b in sorted(found, key=key) for u in found[b]["urls"]]
        for (b, u), (size, when) in zip(todo, pool.map(lambda x: answers(x[1]), todo)):
            print("%-8s %-9s %s %s" % (found[b]["version"], b, size, when))
            if size and not any(o["build"] == b for o in out):
                out.append({"version": found[b]["version"], "build": b, "size": size, "url": u})
    gone = [found[b]["version"] + " " + b for b in sorted(found, key=key) if not any(o["build"] == b for o in out)]
    print("%d of %d builds are still there; gone: %s" % (len(out), len(found), ", ".join(gone) or "none"))
    if len(sys.argv) > 1:
        with open(sys.argv[1], "w") as f:
            f.write("[\n" + ",\n".join(" " + json.dumps(o) for o in out) + "\n]\n")
