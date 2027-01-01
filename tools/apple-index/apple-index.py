#!/usr/bin/env python3
"""apple-index.py OUT.json [--devices OUT2.json] [--images FOLDER] [--only NAME,...]: one list of what Apple offers, asked from Apple's own servers: restore images (IPSW), whole updates, installers,
Intel recovery systems and Apple Diagnostics, each with version, build, models, address, size and checksum. AppleDB adds the restore images and updates that Apple no longer names but still serves.

--devices also writes the restore images of iPhones, iPads, Apple TVs, HomePods, Vision Pro and the T2 chip. --images downloads every recovery system and diagnostics image, checks Apple's signature on it and
reads its version and build, which the recovery service doesn't say; without it those entries have none, unless OUT.json had them already. README.md says where each list comes from."""
import argparse
import base64
import collections
import datetime
import gzip
import hashlib
import json
import pathlib
import plistlib
import re
import secrets
import ssl
import struct
import subprocess
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor

HERE = pathlib.Path(__file__).resolve().parent
ROOT_CA = "https://www.apple.com/appleca/AppleIncRootCertificate.cer"
ROOT_CA_SHA256 = "b0b1730ecbc7ff4505142c49f1295e6eda6bcaed7e2c68c5be91b5a11001f024"
MESU = "https://mesu.apple.com/assets/"
ITUNES = "https://s.mzstatic.com/version"
GDMF = "https://gdmf.apple.com/v2/"
OSRECOVERY = "http://osrecovery.apple.com/"
APPLEDB = "https://api.appledb.dev/main.json"
CATALOG = "https://swscan.apple.com/content/catalogs/others/index-%s.sucatalog"
OLD = "10.15-10.14-10.13-10.12-10.11-10.10-10.9-mountainlion-lion-snowleopard-leopard.merged-1"
CATALOGS = ["27-26-15-14-13-12-10.16-" + OLD, "26-15-14-13-12-10.16-" + OLD, "15-14-13-12-10.16-" + OLD, "27-1", "26-1", "15-1", "14-1", "13-1", "12-1", "10.16-1", OLD]
PAGES = ["102662", "106383", "106387"]
MAC_RELEASES = "60b55e25-a8ed-4f45-826c-c1495a4ccc65"
ZEROS = "0" * 17
APPLE = re.compile(r"https?://([a-z0-9-]+\.)*(apple|cdn-apple)\.com/")
context = None
volunteers = None
trouble = []


def ask(url, data=None, headers=None, method=None, timeout=60, tries=4):
    for n in range(tries):
        try:
            request = urllib.request.Request(url, data, {"User-Agent": "curl/8", **(headers or {})}, method=method)
            with urllib.request.urlopen(request, timeout=timeout, context=context if url.startswith(GDMF) else None) as r:
                body = r.read()
                return r.status, r.headers, gzip.decompress(body) if body[:2] == b"\x1f\x8b" else body
        except urllib.error.HTTPError as e:
            if e.code not in (429, 500, 502, 503, 504) or n == tries - 1:
                return e.code, e.headers, e.read()
        except OSError:
            if n == tries - 1:
                raise
        time.sleep(2 ** n)


def get(url, expect=200, **more):
    code, _, body = ask(url, **more)
    if code != expect:
        raise OSError("%s: HTTP %d" % (url, code))
    return body


def size_of(url, headers=None):
    """The size of a file that is still there, else None."""
    code, head, _ = ask(url, headers=headers, method="HEAD", timeout=30)
    return int(head.get("Content-Length") or 0) or None if code == 200 else None


def secure(url):
    return re.sub(r"^http://(?=(swcdn|updates\.cdn-apple|appldnld|secure-appldnld|swdist)\.)", "https://", url.replace("://updates-http.cdn-apple.com/", "://updates.cdn-apple.com/"))


def trust_apple():
    """gdmf.apple.com has a certificate of Apple's own root, which Linux doesn't know."""
    global context
    root = get(ROOT_CA)
    if hashlib.sha256(root).hexdigest() != ROOT_CA_SHA256:
        raise SystemExit("apple-index: another root certificate than Apple's")
    context = ssl.create_default_context(cadata=root)


def restores(listing, os):
    """Apple's own lists of restore images, as Finder, Apple Configurator and Virtualization read them."""
    found = {}
    names = {"iPhone": "iOS", "iPod": "iOS", "iPad": "iPadOS", "AppleTV": "tvOS", "AudioAccessory": "audioOS", "HomeAccessory": "homeOS"}
    for about in listing["MobileDeviceSoftwareVersionsByVersion"].values():
        for model, builds in about["MobileDeviceSoftwareVersions"].items():
            todo = [builds]
            while todo:
                one = todo.pop()
                if "FirmwareURL" in one:
                    if APPLE.match(one["FirmwareURL"]) and one["FirmwareURL"].endswith(".ipsw"):
                        address = secure(one["FirmwareURL"])
                        e = found.setdefault(address, {"kind": "restore", "os": os or names.get(re.match(r"[A-Za-z]+", model)[0], "?"), "version": one["ProductVersion"], "build": one["BuildVersion"], "for": set(), "address": address})
                        e["for"].add(model)
                        if one.get("FirmwareSHA1"):
                            e["sha1"] = one["FirmwareSHA1"]
                else:
                    todo += [v for v in one.values() if isinstance(v, dict)]
    return list(found.values())


def mesu(name, os):
    return restores(plistlib.loads(get(MESU + name)), os)


def itunes():
    return restores(plistlib.loads(get(ITUNES)), None)


def pallas(kind, model, version=None):
    body = {"ClientVersion": 2, "AssetType": kind, "AssetAudience": MAC_RELEASES, "HWModelStr": model, "ProductVersion": "0", "BuildVersion": "0", "Build": "0", "CompatibilityVersion": 20}
    if version:
        body |= {"RequestedProductVersion": version, "Supervised": True, "DelayRequested": False}
    code, _, answer = ask(GDMF + "assets", json.dumps(body).encode(), {"Content-Type": "application/json"})
    if code != 200:
        return []
    return json.loads(base64.urlsafe_b64decode(answer.split(b".")[1] + b"=="))["Assets"]


def updates():
    """Whole updates from the server that Software Update asks. It names the newest of each release, and by version those that a company may still hold its Macs to (v2/pmv)."""
    sets = json.loads(get(GDMF + "pmv"))
    macs = [r for s in ("PublicAssetSets", "AssetSets") for r in sets[s]["macOS"]]
    models = {d for r in macs for d in r["SupportedDevices"] if not re.match("Mac-|VMM|X", d)}
    wanted = [("com.apple.MobileAsset.MacSoftwareUpdate", m, None) for m in sorted(models)]
    for kind in ("MacRecoveryOSUpdate", "SFRSoftwareUpdate"):
        wanted += [("com.apple.MobileAsset." + kind, m, None) for m in ("J274AP", "J773gAP") if m in models]
    for r in macs:
        named = [d for d in r["SupportedDevices"] if d in models]
        for m in sorted(named, key=lambda d: d not in ("VMA2MACOSAP", "J274AP"))[:2] + named[-1:]:
            wanted.append(("com.apple.MobileAsset.MacSoftwareUpdate", m, r["ProductVersion"]))
    found = {}
    with ThreadPoolExecutor(6) as pool:
        for (kind, model, _), assets in zip(wanted, pool.map(lambda w: pallas(*w), wanted)):
            for a in assets:
                if a.get("PrerequisiteBuild"):
                    continue
                address = a["__BaseURL"] + a["__RelativePath"]
                e = found.setdefault(address, {"kind": "update" if kind.endswith("MacSoftwareUpdate") else "recovery-update", "os": "macOS", "version": a["OSVersion"], "build": a["Build"], "for": set(), "address": address,
                                               "bytes": a["_DownloadSize"]})
                e["for"] |= {model} | set(a.get("SupportedDeviceModels", []))
                digest = base64.b64decode(a["_Measurement"]).hex()
                e[{40: "sha1", 64: "sha256"}[len(digest)]] = digest
    wanted_builds = {(r["ProductVersion"], r["Build"]): r for r in macs}
    for e in found.values():
        if r := wanted_builds.get((e["version"], e["build"])):
            e["for"] |= set(r["SupportedDevices"])
            e["until"] = r["ExpirationDate"]
    return list(found.values())


def table(address):
    """The names in a zip file on Apple's server, with place and packed size, from its end alone."""
    def part(start, length):
        return get(address, headers={"Range": "bytes=%d-%d" % (start, start + length - 1)}, expect=206)
    total = size_of(address)
    tail = part(total - 70000, 70000)
    at = tail.rfind(b"PK\x05\x06")
    size, start = struct.unpack("<II", tail[at + 12:at + 20])
    wide = tail.rfind(b"PK\x06\x07", 0, at)
    if wide >= 0 and 0xFFFFFFFF in (size, start):
        size, start = struct.unpack("<QQ", part(struct.unpack("<Q", tail[wide + 8:wide + 16])[0], 56)[40:56])
    listing, found, p = part(start, size), {}, 0
    while listing[p:p + 4] == b"PK\x01\x02":
        packed, full, n, extra, note, offset = struct.unpack("<20xIIHHH8xI", listing[p:p + 46])
        name, rest = listing[p + 46:p + 46 + n].decode(), listing[p + 46 + n:p + 46 + n + extra]
        while len(rest) >= 4:
            kind, length = struct.unpack("<HH", rest[:4])
            if kind == 1:
                more = [x for x, in struct.iter_unpack("<Q", rest[4:4 + length // 8 * 8])]
                full, packed, offset = (more.pop(0) if v == 0xFFFFFFFF else v for v in (full, packed, offset))
            rest = rest[4 + length:]
        found[name] = (offset, packed)
        p += 46 + n + extra + note
    return found


def holds(entries):
    """A whole update since macOS 11 has the recovery systems of both kinds of Mac and Apple Diagnostics in it, each at a place that can be downloaded alone."""
    wanted = {"AssetData/Restore/BaseSystem.dmg": "recovery x86_64", "AssetData/payloadv2/basesystem_patches/x86_64BaseSystem.dmg": "recovery x86_64", "AssetData/payloadv2/basesystem_patches/arm64eBaseSystem.dmg": "recovery arm64",
              "AssetData/boot/Firmware/arm64eBaseSystem.dmg": "recovery arm64", "AssetData/Restore/AppleDiagnostics.dmg": "diagnostics"}

    def one(e):
        try:
            files = table(e["address"])
        except (OSError, struct.error) as x:
            trouble.append("%s: %r" % (e["address"], x))
            return
        e["holds"] = {wanted[n]: [n, *files[n]] for n in wanted if n in files}
    with ThreadPoolExecutor(12) as pool:
        list(pool.map(one, entries))


def boards_of(text):
    return set(re.findall(r"Mac-[0-9A-F]{8,16}\b", text))


def installers():
    """Whole installers in the catalogs of Apple's older Software Update. A catalog's file says what version it is and for which boards."""
    products = {}
    for name in CATALOGS:
        try:
            products |= plistlib.loads(get(CATALOG % name))["Products"]
        except OSError as e:
            trouble.append(str(e))
    kinds = {"InstallAssistant.pkg": "installer", "InstallESDDmg.pkg": "installer-parts", "BaseSystem.dmg": "recovery", "AppleDiagnostics.dmg": "diagnostics"}
    wanted = []
    for key, p in products.items():
        parts = {q["URL"].rsplit("/", 1)[-1]: q for q in p.get("Packages", [])}
        if kinds.keys() & parts.keys():
            wanted.append((key, p, parts))

    def look(one):
        key, p, parts = one
        about = get(secure(p["Distributions"].get("English") or p["Distributions"]["en"])).decode("utf-8", "replace")
        names = dict(re.findall(r"<key>(VERSION|BUILD)</key>\s*<string>([^<]*)</string>", about))
        boards = boards_of(" ".join(re.findall(r"(?:boardI[Dd]s|supportedBoardIDs)\s*=\s*\[([^\]]*)\]", about))) | set(re.findall(r"\b[JXV][0-9A-Z]+[a-z]*AP\b", about))
        out = []
        for name in kinds.keys() & parts.keys():
            e = {"kind": kinds[name], "os": "macOS", "version": names.get("VERSION"), "build": names.get("BUILD"), "for": set(boards), "address": secure(parts[name]["URL"]), "bytes": parts[name]["Size"], "product": key,
                 "date": str(p["PostDate"])[:10]}
            lists = [secure(q["URL"]) for n, q in parts.items() if n == name.rsplit(".", 1)[0] + ".chunklist"] or [secure(parts[name]["IntegrityDataURL"])] * ("IntegrityDataURL" in parts[name])
            if lists:
                e["pieces"] = lists[0]
            if len(parts[name].get("Digest", "")) == 40:
                e["digest"] = parts[name]["Digest"]
            out.append(e)
        return out

    with ThreadPoolExecutor(8) as pool:
        return [e for l in pool.map(look, wanted) for e in l]


def support_pages():
    """The disk images on Apple's pages on old installers."""
    out = []
    for page in PAGES:
        try:
            text = get("https://support.apple.com/en-us/" + page, headers={"User-Agent": "Mozilla/5.0"}).decode("utf-8", "replace")
        except OSError as e:
            trouble.append(str(e))
            continue
        for address, name in re.findall(r'href="(https?://[a-z.-]*cdn-apple\.com/[^"]+\.dmg)"[^>]*>(?:<[^>]*>)*([^<]*)', text):
            version = re.search(r"10\.\d+", name) or re.search(r"(?:macOS|OS X)[^<]{0,40}?(10\.\d+)", text)
            e = {"kind": "installer", "os": "macOS", "version": version[version.lastindex or 0] if version else None, "for": set(), "address": secure(address), "page": page}
            if e["address"] not in {x["address"] for x in out}:
                out.append(e)
    return out


def service(what, board, number=ZEROS, os="default"):
    """What a Mac's firmware asks for Internet Recovery. The number is zeros, or zeros with the code that all boards of a model have; no Mac has it."""
    agent = {"User-Agent": "InternetRecovery/1.0"}
    _, head, _ = ask(OSRECOVERY, headers=agent)
    cookie = re.search(r"session=[^;]*", head.get("Set-Cookie", ""))
    body = "cid=%s\nsn=%s\nbid=%s\nk=%s\nfg=%s\nos=%s" % (secrets.token_hex(8).upper(), number, board, secrets.token_hex(32).upper(), secrets.token_hex(32).upper(), os)
    code, _, answer = ask(OSRECOVERY + "InstallationPayload/" + what, body.encode(), agent | {"Cookie": cookie[0], "Content-Type": "text/plain"})
    if code != 200:
        return None
    told = dict(l.split(": ", 1) for l in answer.decode("latin1").splitlines() if ": " in l)
    return told if APPLE.match(told.get("AU", "")) and APPLE.match(told.get("CU", "")) else None


def recoveries(extra):
    codes = collections.defaultdict(list)
    for line in (HERE / "boards.txt").read_text().splitlines():
        if line and line[0] != "#":
            board, *code = line.split()
            codes[board] += code
    wanted = [("RecoveryImage", b, n, os) for b in sorted(codes.keys() | extra) for n in [ZEROS] + codes[b] for os in ("default", "latest")] + [("Diagnostics", b, n, "default") for b in sorted(codes.keys() | extra) for n in [ZEROS] + codes[b]]
    found, refused = {}, collections.defaultdict(set)
    with ThreadPoolExecutor(6) as pool:
        for (what, board, number, os), told in zip(wanted, pool.map(lambda w: service(*w), wanted)):
            if not told:
                refused[what].add(board)
                continue
            e = found.setdefault(told["AU"], {"kind": "recovery" if what == "RecoveryImage" else "diagnostics", "os": "macOS", "version": None, "build": None, "for": set(), "address": told["AU"], "pieces": told["CU"],
                                              "product": told["AP"], "ask": []})
            e["for"].add(board)
            e["ask"].append([board, number, os])
            e["told"] = told
    for what, boards in refused.items():
        rest = boards - {b for e in found.values() if e["kind"] == ("recovery" if what == "RecoveryImage" else "diagnostics") for b in e["for"]}
        print("%s: Apple refuses %d boards: %s" % (what, len(rest), " ".join(sorted(rest))))
    for e in found.values():
        e["bytes"] = size_of(e["address"], {"User-Agent": "InternetRecovery/1.0", "Cookie": "AssetToken=" + e["told"]["AT"]})
        e["ask"] = sorted(e["ask"])
    return list(found.values())


def signed_pieces(data):
    """Apple's signed list of a file's pieces: their sizes and sums."""
    key = int((HERE / "chunklist-key.txt").read_text().replace("\n", ""), 16)
    if data[:4] != b"CNKL" or data[8:11] != b"\x01\x01\x01":
        raise ValueError("unknown list of pieces")
    count, at, end = (int.from_bytes(data[i:i + 8], "little") for i in (12, 20, 28))
    if end != at + 36 * count or len(data) != end + 256:
        raise ValueError("a list of pieces that isn't whole")
    made = pow(int.from_bytes(data[end:], "little"), 65537, key)
    if made != int("1" + "ff" * 202 + "00" + "3031300d060960864801650304020105000420" + hashlib.sha256(data[:end]).hexdigest(), 16):
        raise ValueError("a list of pieces without Apple's signature")
    return [(int.from_bytes(data[i:i + 4], "little"), data[i + 4:i + 36]) for i in range(at, end, 36)]


def fetch(e, folder):
    """A recovery system or diagnostics image, checked piece by piece. Says its sha256."""
    to, sums = folder / (hashlib.sha1(e["address"].encode()).hexdigest()[:12] + ".dmg"), hashlib.sha256()
    told = e.get("told")
    agent = {"User-Agent": "InternetRecovery/1.0"}
    pieces = signed_pieces(get(e["pieces"], headers=agent | ({"Cookie": "AssetToken=" + told["CT"]} if told else {})))
    for n in range(4):
        try:
            request = urllib.request.Request(e["address"], headers=agent | ({"Cookie": "AssetToken=" + told["AT"]} if told else {}))
            sums, short = hashlib.sha256(), hashlib.sha1()
            with urllib.request.urlopen(request, timeout=60) as r, open(to, "wb") as out:
                for size, want in pieces:
                    part = r.read(size)
                    if len(part) != size or hashlib.sha256(part).digest() != want:
                        raise OSError("a piece that isn't Apple's")
                    sums.update(part), short.update(part)
                    out.write(part)
            break
        except OSError:
            if n == 3:
                raise
            time.sleep(2 ** n)
    if e.get("digest") and e["digest"] != short.hexdigest():
        trouble.append("%s: the catalog's digest isn't its sha1" % e["address"])
    e["sha256"], e["bytes"] = sums.hexdigest(), sum(s for s, _ in pieces)
    return to


def inside(image, folder):
    """Version and build in a disk image, by 7-Zip."""
    work = folder / (image.stem + ".d")
    subprocess.run(["7z", "x", "-y", "-o" + str(work), str(image), "-ir!SystemVersion.plist", "-ir!*.diagnostics*/*nfo.plist", "-ir!AHT-Loading.bmp", "-ir!*.hfs", "-ir!*.apfs"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for inner in [p for p in work.rglob("*") if p.is_file() and p.suffix in (".hfs", ".apfs")]:
        subprocess.run(["7z", "x", "-y", "-o" + str(inner) + ".d", str(inner), "-ir!SystemVersion.plist", "-ir!*.diagnostics*/*nfo.plist"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        inner.unlink()
    found = (None, None)
    for p in work.rglob("SystemVersion.plist"):
        d = plistlib.loads(p.read_bytes())
        found = d["ProductVersion"], d["ProductBuildVersion"]
    for p in [*work.rglob(".diagnostics/Info.plist")]:
        found = plistlib.loads(p.read_bytes()).get("CFBundleShortVersionString"), None
    if any(work.glob("AHT*")) or any(work.rglob("CommonAHTResources")):
        found = "Apple Hardware Test", None
    subprocess.run(["rm", "-rf", str(work)])
    return found


def appledb(systems, types):
    """What a list kept by volunteers knows of Apple's files: also those that Apple no longer names."""
    global volunteers
    volunteers = volunteers or json.loads(get(APPLEDB, timeout=300))["ios"]
    out = []
    for r in volunteers:
        if r.get("osStr") not in systems or r.get("beta") or r.get("rc") or r.get("simulator") or r.get("sdk"):
            continue
        for s in r.get("sources") or []:
            if s["type"] not in types or s.get("prerequisiteBuild"):
                continue
            links = [l["url"] for l in s.get("links", []) if APPLE.match(l["url"])]
            if not links:
                continue
            e = {"kind": types[s["type"]], "os": r["osStr"], "version": r["version"], "build": r.get("build"), "for": set(s.get("deviceMap", [])), "address": secure(sorted(links, key=lambda u: "updates.cdn-apple" not in u)[0]), "bytes": s.get("size"),
                 "date": r.get("released")}
            sums = s.get("hashes") or {}
            e |= {k: sums[h] for k, h in (("sha1", "sha1"), ("sha256", "sha2-256")) if isinstance(sums.get(h), str)}
            if s["type"] == "ipsw":
                signed = r.get("signed")
                e["signed"] = signed if isinstance(signed, bool) else bool(set(signed or []) & e["for"])
            out.append(e)
    return out


def merged(lists):
    """One entry for each address; what Apple says comes first."""
    out = {}
    for source, entries in lists:
        for e in entries:
            have = out.setdefault(e["address"], {"from": []})
            if source not in have["from"]:
                have["from"].append(source)
            for k, v in e.items():
                if k == "for":
                    have[k] = have.get(k, set()) | v
                elif v is not None and have.get(k) is None:
                    have[k] = v
                elif k in ("bytes", "sha1", "sha256", "build") and v is not None and str(have[k]).lower() != str(v).lower():
                    trouble.append("%s: %s says %s %s, %s %s" % (e["address"].rsplit("/", 1)[-1], source, k, v, have["from"][0], have[k]))
    return list(out.values())


def order(e):
    return [int(x) for x in re.findall(r"\d+", e.get("version") or "0")[:4]], e.get("build") or "", e["kind"], e["address"]


def write(path, entries, now):
    """Models that several files share are written once."""
    sets = {}
    keys = ["kind", "os", "version", "build", "date", "address", "bytes", "sha1", "sha256", "digest", "holds", "pieces", "product", "page", "ask", "until", "signed", "offered", "from", "for"]
    lines = []
    for e in sorted(entries, key=order, reverse=True):
        e["for"] = sets.setdefault(tuple(sorted(e["for"])), len(sets))
        lines.append(json.dumps({k: e[k] for k in keys if e.get(k) is not None and e[k] != []}))
    pathlib.Path(path).write_text('{"made": "%s", "models": [\n%s\n], "files": [\n%s\n]}\n' % (now, ",\n".join(json.dumps(m) for m in sets), ",\n".join(lines)))


def alive(entries):
    """Which files Apple still serves, and their size."""
    def one(e):
        try:
            size = size_of(e["address"])
        except OSError:
            return
        e["offered"] = size is not None
        if size and e.get("bytes") and size != e["bytes"]:
            trouble.append("%s: %d bytes, not %d" % (e["address"], size, e["bytes"]))
        e["bytes"] = size or e.get("bytes")
    with ThreadPoolExecutor(24) as pool:
        list(pool.map(one, [e for e in entries if "told" not in e]))


def summary(entries):
    for kind in sorted({(e["os"], e["kind"]) for e in entries}):
        these = [e for e in entries if (e["os"], e["kind"]) == kind]
        for name, part in (("offered", [e for e in these if e.get("offered")]), ("gone", [e for e in these if e.get("offered") is False]), ("not asked", [e for e in these if "offered" not in e])):
            if part:
                versions = list(dict.fromkeys("%s %s" % (e.get("version"), e.get("build")) for e in sorted(part, key=order)))
                print("%-10s %-16s %-9s %5d files, %4d builds: %s" % (*kind, name, len(part), len(versions), ", ".join(versions if len(versions) < 130 else versions[:4] + ["..."] + versions[-4:])))


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("out")
    p.add_argument("--devices")
    p.add_argument("--images")
    p.add_argument("--only", help="restore, updates, installers, pages, recovery, appledb")
    a = p.parse_args()
    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%MZ")
    only = a.only.split(",") if a.only else None
    trust_apple()
    lists = []

    def source(name, group, make):
        if only and group not in only:
            return
        began = time.time()
        try:
            lists.append((name, make()))
            print("%-22s %5d files, %3d s" % (name, len(lists[-1][1]), time.time() - began), flush=True)
        except (OSError, ValueError, KeyError, TypeError) as e:
            trouble.append("%s: %r" % (name, e))

    source("mesu.apple.com", "restore", lambda: mesu("macos/com_apple_macOSIPSW/com_apple_macOSIPSW.xml", "macOS"))
    source("gdmf.apple.com", "updates", updates)
    source("swscan.apple.com", "installers", installers)
    source("support.apple.com", "pages", support_pages)
    seen = {b for _, l in lists for e in l for b in e["for"] if b.startswith("Mac-")}
    source("osrecovery.apple.com", "recovery", lambda: recoveries(seen))
    source("appledb.dev", "appledb", lambda: appledb(["macOS", "OS X", "Mac OS X"], {"ipsw": "restore", "ota": "update", "installassistant": "installer"}))
    macs = merged(lists)
    told = {}
    for name, l in lists:
        for e in l:
            if "told" in e:
                told[e["address"]] = e["told"]
    alive(macs)
    for e in macs:
        if "told" in e:
            e["offered"] = bool(e.get("bytes"))

    known = {}
    if pathlib.Path(a.out).exists():
        known = {e["address"]: e for e in json.loads(pathlib.Path(a.out).read_text())["files"]}
    images = [e for e in macs if e["kind"] in ("recovery", "diagnostics") and e.get("pieces")]
    for e in images:
        for k in ("version", "build", "sha256"):
            if not e.get(k) and known.get(e["address"], {}).get(k):
                e[k] = known[e["address"]][k]
    for e in macs:
        if "holds" in known.get(e["address"], {}):
            e["holds"] = known[e["address"]]["holds"]
    holds([e for e in macs if e["kind"] == "update" and e.get("offered") and "holds" not in e])
    if a.images:
        folder = pathlib.Path(a.images)
        folder.mkdir(parents=True, exist_ok=True)

        def read(e):
            if e.get("sha256") and e.get("version"):
                return
            try:
                image = fetch(e, folder)
                version, build = inside(image, folder)
                print("%-12s %-9s %-10s %10d  %s" % (e["kind"], version, build, e["bytes"], e["address"]), flush=True)
                if version:
                    e["version"], e["build"] = version, build
                image.unlink()
            except (OSError, ValueError) as x:
                trouble.append("%s: %r" % (e["address"], x))
        with ThreadPoolExecutor(4) as pool:
            list(pool.map(read, images))
    write(a.out, macs, now)
    summary(macs)
    for what in ("recovery x86_64", "recovery arm64", "diagnostics"):
        print("in whole updates: %s of %s" % (what, ", ".join("%s %s" % (e["version"], e["build"]) for e in sorted(macs, key=order) if what in e.get("holds", {}))))

    if a.devices:
        lists.clear()
        source("s.mzstatic.com", "restore", itunes)
        source("mesu.apple.com", "restore", lambda: mesu("visionos/com_apple_visionOSIPSW/com_apple_visionOSIPSW.xml", "visionOS") + mesu("bridgeos/com_apple_bridgeOSIPSW/com_apple_bridgeOSIPSW.xml", "bridgeOS"))
        source("appledb.dev", "appledb", lambda: appledb({r.get("osStr") for r in volunteers or []} - {"macOS", "OS X", "Mac OS X"}, {"ipsw": "restore"}))
        devices = merged(lists)
        write(a.devices, devices, now)
        summary(devices)
    for t in sorted(set(trouble))[:60]:
        print("NOTE " + t)


if __name__ == "__main__":
    sys.exit(main())
