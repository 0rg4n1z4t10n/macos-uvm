#!/usr/bin/env python3
"""fetch.py VERSION[-BUILD] WHAT OUT: one of Apple's files by macs.json, from Apple's servers and checked by Apple's signature. WHAT is "recovery", Intel's recovery system, from the recovery service where it has that build and
otherwise out of a whole update, or "diagnostics" out of a whole update."""
import hashlib
import importlib.util
import json
import pathlib
import struct
import sys
import time
import urllib.request
import zlib

HERE = pathlib.Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("index", HERE / "apple-index.py")
index = importlib.util.module_from_spec(spec)
spec.loader.exec_module(index)


def part(address, start, length):
    return urllib.request.Request(address, headers={"Range": "bytes=%d-%d" % (start, start + length - 1), "User-Agent": "curl/8"})


def member(address, offset, packed):
    """What one file of a zip file holds, without the rest."""
    head = index.get(address, headers={"Range": "bytes=%d-%d" % (offset, offset + 29)}, expect=206)
    way, n, extra = struct.unpack("<8xH16xHH", head)
    start, done, unpack = offset + 30 + n + extra, 0, zlib.decompressobj(-15) if way == 8 else None
    for tries in range(8):
        try:
            with urllib.request.urlopen(part(address, start + done, packed - done), timeout=60) as r:
                while block := r.read(min(1 << 20, packed - done)):
                    done += len(block)
                    yield unpack.decompress(block) if unpack else block
        except OSError:
            time.sleep(2 ** tries)
        if done == packed:
            return
    raise OSError("the download of %s broke off" % address)


def main():
    (version, _, build), what, out = sys.argv[1].partition("-"), sys.argv[2], pathlib.Path(sys.argv[3])
    files = [e for e in json.loads((HERE / "macs.json").read_text())["files"] if e["version"] == version and build in ("", e["build"]) and e.get("offered")]
    asked = next((e for e in files if e["kind"] == what and "ask" in e), None)
    if asked:
        told = index.service("RecoveryImage", *asked["ask"][0])
        e = {"address": told["AU"], "pieces": told["CU"], "told": told}
        if told["AU"] != asked["address"]:
            sys.exit("fetch.py: the recovery service now gives another file for that board, macs.json is out of date")
        index.fetch(e, out.resolve().parent).rename(out)
        if e["sha256"] != asked["sha256"]:
            sys.exit("fetch.py: not the file of macs.json")
        return
    key, name = ("recovery x86_64", "BaseSystem") if what == "recovery" else ("diagnostics", "AppleDiagnostics")
    whole = next((e for e in files if key in e.get("holds", {})), None)
    if not whole:
        sys.exit("fetch.py: no %s of %s" % (what, sys.argv[1]))
    _, offset, packed = whole["holds"][key]
    pieces = index.signed_pieces(b"".join(member(whole["address"], *index.table(whole["address"])["AssetData/Restore/%s.chunklist" % name])))
    rest, at = b"", 0
    with open(out, "wb") as to:
        for block in member(whole["address"], offset, packed):
            rest += block
            while at < len(pieces) and len(rest) >= pieces[at][0]:
                size, want = pieces[at]
                if hashlib.sha256(rest[:size]).digest() != want:
                    out.unlink()
                    sys.exit("fetch.py: piece %d isn't Apple's" % at)
                to.write(rest[:size])
                rest, at = rest[size:], at + 1
    if at < len(pieces) or rest:
        out.unlink()
        sys.exit("fetch.py: not as long as Apple says")


if __name__ == "__main__":
    main()
