#!/usr/bin/env python3
"""tweak.py CONFIG.plist JSON: merge JSON into an OpenCore config.

"hex:..." strings become data. A key ending in + appends to a list.
"""
import json, plistlib, sys


def conv(v):
    if isinstance(v, str) and v.startswith("hex:"):
        return bytes.fromhex(v[4:])
    if isinstance(v, dict):
        return {k: conv(x) for k, x in v.items()}
    if isinstance(v, list):
        return [conv(x) for x in v]
    return v


def merge(dst, src):
    for k, v in src.items():
        if k.endswith("+"):
            dst.setdefault(k[:-1], []).extend(v)
        elif isinstance(v, dict) and isinstance(dst.get(k), dict):
            merge(dst[k], v)
        else:
            dst[k] = v


cfg = plistlib.load(open(sys.argv[1], "rb"))
merge(cfg, conv(json.loads(sys.argv[2])))
plistlib.dump(cfg, open(sys.argv[1], "wb"))
