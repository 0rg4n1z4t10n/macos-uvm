#!/usr/bin/env python3
"""releases.py: what each release in releases.json downloads for its recovery and for all of it, read from Apple's restore images and whole updates: tables of contents and manifests, nothing else.
Prints one line of JSON for each. releases.py --put LINES writes them into releases.json, and
releases.py --intel FILE puts the Intel releases of intel-guests/releases-intel.json there."""
import concurrent.futures
import importlib.util
import json
import pathlib
import plistlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
LIST = HERE / "../releases.json"
RECOVERY = [("RestoreKernelCache", "KernelCache"), ("RestoreDeviceTree", "DeviceTree"), ("RestoreTrustCache", "StaticTrustCache"), ("RestoreRamDisk",), ("Ap,BaseSystemTrustCache", "BaseSystemTrustCache"), ("BaseSystem",)]
FULL = [("OS",), ("Cryptex1,SystemOS",), ("Cryptex1,AppOS",), ("Ap,SystemVolumeCanonicalMetadata",)]


def sizes(r):
    spec = importlib.util.spec_from_file_location("apple_parts", HERE / "apple-parts.py")
    parts = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(parts)
    parts.IMAGE = "https://updates.cdn-apple.com/" + r["recovery"]["address"]
    told = {"version": r["version"], "build": r["build"]}
    try:
        files = parts.entries()
        under = "" if "BuildManifest.plist" in files else "AssetData/boot/"
        manifest = plistlib.loads(parts.read(files[under + "BuildManifest.plist"]))
    except Exception as e:
        return told | {"bad": type(e).__name__ + " " + str(e)[:200]}
    ids = [i for i in manifest["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "vma2macosap"] or [i for i in manifest["BuildIdentities"] if i["Info"]["DeviceClass"].lower() == "j274ap"]
    ids.sort(key=lambda i: i["Info"].get("RestoreBehavior") != "Erase")
    if not ids:
        return told | {"bad": "no part for a VM"}
    told["for"] = ids[0]["Info"]["DeviceClass"]
    told["whole"] = parts.size_of(parts.IMAGE)
    found = {}
    for key in RECOVERY + FULL:
        path = next((i["Manifest"][k]["Info"].get("Path") for i in ids for k in key if "Path" in i["Manifest"].get(k, {}).get("Info", {})), None)
        if not path:
            continue
        at = next((p for p in (path, under + path) if p in files), None) or next((n for n in files if key == ("BaseSystem",) and n.endswith("arm64eBaseSystem.dmg")), None)
        found[key[0]] = [at or "missing " + path] + (list(files[at][1:3]) if at else [0, 0])
    told["recovery"] = sum(v[1] for k, v in found.items() if (k,) not in FULL)
    told["full"] = sum(v[1] for k, v in found.items() if (k,) in FULL)
    if told["full"] and told["for"].lower() == "vma2macosap":
        told["disk"] = found.get("OS", [0, 0, 0])[2]
    if under or "--parts" in sys.argv:
        told["parts"] = found
    return told


def write(releases):
    LIST.write_text("[\n" + ",\n".join(json.dumps(r) for r in releases) + "\n]\n")


def with_intel(releases, file):
    """Newest first, as the others. The last build of a version that Apple still offers goes by the version alone, the others by version and build."""
    intel = [dict(r) for r in json.loads(pathlib.Path(file).read_text())["releases"]]
    plain = {}
    for r in sorted(reversed(intel), key=lambda r: r["recovery"]["from"] == "none"):
        plain.setdefault(r["version"], r["build"])
    kept = [r for r in releases if r["arch"] != "x86_64"]
    for r in reversed(intel):
        one = {"version": r["version"], "build": r["build"], "arch": "x86_64"}
        if plain[r["version"]] != r["build"]:
            one["name"] = r["version"] + "-" + r["build"]
        for kind in ("recovery", "full"):
            one[kind] = {k: r[kind][k] for k in ("from", "bytes", "why") if r[kind].get(k)}
        kept.append(one)
    return kept


def main():
    releases = json.loads(LIST.read_text())
    if "--intel" in sys.argv:
        return write(with_intel(releases, sys.argv[sys.argv.index("--intel") + 1]))
    if "--put" in sys.argv:
        have = {}
        for line in open(sys.argv[sys.argv.index("--put") + 1]):
            if line.startswith("{"):
                t = json.loads(line)
                have[t["version"], t["build"]] = t
        for r in releases:
            t = have.get((r["version"], r["build"]))
            if not t or "bad" in t:
                continue
            r["recovery"]["bytes"] = t["recovery"]
            if r["full"]["from"] == "image":
                r["full"]["bytes"] = t["full"]
        return write(releases)
    with concurrent.futures.ThreadPoolExecutor(12) as pool:
        for t in pool.map(sizes, [r for r in releases if r["arch"] == "arm64" and r["recovery"].get("address")]):
            print(json.dumps(t), flush=True)


if __name__ == "__main__":
    main()
