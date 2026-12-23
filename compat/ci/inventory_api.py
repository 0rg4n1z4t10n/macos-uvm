#!/usr/bin/env python3
"""Talk to Apple's recovery service, the one Macs use for Internet Recovery."""
import random, urllib.request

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
