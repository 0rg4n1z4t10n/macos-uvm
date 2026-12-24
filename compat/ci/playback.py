#!/usr/bin/env python3
"""Does the Wayback Machine hand out the large files that it lists? First bytes only: playback.py"""
import http.client, os, time, urllib.parse
from concurrent.futures import ThreadPoolExecutor

here = os.path.dirname(os.path.abspath(__file__))


def ask(url, hops=0):
    u, t = urllib.parse.urlsplit(url), time.time()
    c = http.client.HTTPSConnection(u.netloc, timeout=280)
    try:
        c.request("GET", u.path, headers={"User-Agent": "Mozilla/5.0 (installer source check)", "Accept-Encoding": "identity"})
        r = c.getresponse()
        if r.status in (301, 302, 307) and hops < 3:
            to = urllib.parse.urljoin(url, r.getheader("Location"))
            return "-> %s %s" % (to[:70], ask(to, hops + 1)) if "archive.org" in urllib.parse.urlsplit(to).netloc else "-> elsewhere " + to[:80]
        b = r.read(1 << 20) if r.status == 200 else b""
        return "%s length %s, %d bytes %r after %.0f s; %s" % (r.status, r.getheader("Content-Length") or r.getheader("x-archive-orig-content-length"), len(b), b[:4], time.time() - t,
                                                              {k: v[:60] for k, v in r.getheaders() if k.lower() in ("x-archive-src", "x-ts", "content-type", "accept-ranges", "server-timing")})
    except Exception as e:
        return "%s after %.0f s" % (e, time.time() - t)
    finally:
        c.close()


urls = [l.split() for l in open(os.path.join(here, "..", "firsts.txt"))]
urls.append(["18G103", "https://web.archive.org/web/20250629232332id_/http://swcdn.apple.com/content/downloads/17/32/061-26589-A_8GJTCGY9PC/25fhcu905eta7wau7aoafu8rvdm7k1j4el/InstallESDDmg.pkg"])
for build, url in urls:
    for mode in ("id_", "if_"):
        for n in range(2):
            a = ask(url.replace("id_/", mode + "/"))
            print("PLAY %s %s: %s" % (build, mode, a), flush=True)
            if " 200" in " " + a:
                break
            time.sleep(10)
