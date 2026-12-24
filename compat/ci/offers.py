#!/usr/bin/env python3
"""Ask Apple's servers, by header only, which macOS files they still hold: the
addresses in compat/releases.json, and the recovery image of each Mac model
that OpenCore's macrecovery knows. offers.py [BOARDS.json]"""
import json, os, sys
from concurrent.futures import ThreadPoolExecutor
from inventory_api import UA, get, recovery

here = os.path.dirname(os.path.abspath(__file__))


def head(url, headers=None):
    for attempt in range(3):
        try:
            with get(url, headers, method="HEAD") as r:
                return r.status, r.headers.get("Content-Length"), r.headers.get("Last-Modified")
        except Exception as e:
            code = getattr(e, "code", None)
            if code in (403, 404, 410) or attempt == 2:
                return code or str(e), None, None


entries = json.load(open(os.path.join(here, "..", "releases.json")))["addresses"]
with ThreadPoolExecutor(8) as pool:
    for e, (code, size, date) in zip(entries, pool.map(lambda e: head(e["url"]), entries)):
        print("OFFER", json.dumps(dict(e, status=code, size=size and int(size), modified=date)))

for board, model in json.load(open(sys.argv[1])).items() if len(sys.argv) > 1 else ():
    for kind in ("default", "latest"):
        try:
            i = recovery(board, os_type=kind)
            code, size, date = head(i["AU"], dict(UA, Cookie="AssetToken=" + i["AT"]))
            print("RECOVERY", json.dumps({"board": board, "model": model, "os": kind, "product": i.get("AP"), "url": i["AU"], "status": code, "size": size and int(size), "modified": date}))
        except Exception as x:
            print("RECOVERY", json.dumps({"board": board, "model": model, "os": kind, "status": str(x)}))
