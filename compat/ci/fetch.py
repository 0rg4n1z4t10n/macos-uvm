#!/usr/bin/env python3
"""Download one macOS version's recovery image from Apple and check it.

fetch.py VERSION OUT_DIR [--url-only]
fetch.py --board BOARD [--mlb SERIAL] [--os default|latest] - OUT_DIR
Writes OUT_DIR/recovery.dmg. The image is checked against Apple's signed
chunk list (SHA-256 per chunk).
"""
import argparse, hashlib, json, os, struct, sys, time, urllib.error
from inventory_api import UA, get, recovery

ap = argparse.ArgumentParser()
ap.add_argument("version")
ap.add_argument("out")
ap.add_argument("--url-only", action="store_true")
ap.add_argument("--board")
ap.add_argument("--mlb", default="0" * 17)
ap.add_argument("--os", default="default")
a = ap.parse_args()
here = os.path.dirname(os.path.abspath(__file__))
v = {"recovery": [{"board": a.board, "mlb": a.mlb or "0" * 17, "os": a.os or "default"}]} if a.board else next(x for x in json.load(open(os.path.join(here, "..", "versions.json"))) if x["version"] == a.version)
if not v.get("recovery"):
    sys.exit("macOS %s: Apple serves no bootable image" % a.version)
r = v["recovery"][0]
for attempt in range(4):
    try:
        info = recovery(r["board"], r.get("mlb", "0" * 17), r.get("os", "default"))
        break
    except urllib.error.URLError as e:
        if attempt == 3:
            sys.exit("Apple's recovery service: %s" % e)
        print("Apple's recovery service: %s, trying again" % e)
        time.sleep(15)
if a.url_only:
    print(info["AU"])
    sys.exit()
os.makedirs(a.out, exist_ok=True)


def token(t):
    return dict(UA, Cookie="AssetToken=" + t)


chunks = get(info["CU"], token(info["CT"])).read()
magic, hsize, ver, cm, sm, count, coff, soff = struct.unpack_from("<4sIBBBxQQQ", chunks)
assert magic == b"CNKL" and hsize == 0x24
total = 0
with get(info["AU"], token(info["AT"]), timeout=300) as resp, open(os.path.join(a.out, "recovery.dmg"), "wb") as f:
    for i in range(count):
        size, digest = struct.unpack_from("<I32s", chunks, coff + i * 0x24)
        data = b""
        while len(data) < size:
            part = resp.read(size - len(data))
            if not part:
                sys.exit("short read in chunk %d" % i)
            data += part
        if hashlib.sha256(data).digest() != digest:
            sys.exit("chunk %d does not match Apple's list" % i)
        f.write(data)
        total += size
print("macOS %s recovery %s: %d bytes, %d chunks verified" % (a.version, info["AP"], total, count))
