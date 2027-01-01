#!/usr/bin/env python3
"""releases.py LOOK OUT: the list of all public releases of Mac OS X 10.7 to macOS 10.15, with where Apple itself still has the recovery system and the installer of each. LOOK holds the lines
GOT|KIND|PRODUCT|ADDRESS|BYTES|PACKAGE MEMBER|SIGNATURE|PIECES|SIZE|SHA256|VERSION|BUILD|KERNEL|INSTALLER|BYTES that .github/workflows/recovery-look.yml wrote while it unpacked Apple's files on a Linux runner,
UPD|ADDRESS|MEGABYTES|VERSION|BUILD for an update and what it makes of a system, and AT|ADDRESS|FROM|LENGTH for the place of the recovery system's disk image in the disk of an update, so that nobody has to get the whole update.
Builds and dates: the release tables of Wikipedia, 29 December 2026, and what the unpacked files say of themselves."""
import json, re, sys

BUILDS = """
10.7: 2011-07-20 11A511; .1 2011-08-16 11B26; .2 2011-10-12 11C74; .3 2012-02-01 11D50; .4 2012-05-09 11E53; .5 2012-09-19 11G56, 2012-10-04 11G63
10.8: 2012-07-25 12A269; .1 2012-08-23 12B19; .2 2012-09-19 12C54, 2012-10-04 12C60; .3 2013-03-14 12D78; .4 2013-06-04 12E55; .5 2013-09-12 12F37, 2013-10-03 12F45, 2015-03-09 12F2501, 2015-04-08 12F2518,
  2015-06-30 12F2542, 2015-08-13 12F2560
10.9: 2013-10-22 13A603; .1 2013-12-16 13B42; .2 2014-02-25 13C64, 2014-04-22 13C1021; .3 2014-05-15 13D65; .4 2014-06-30 13E28; .5 2014-09-17 13F34, 2015-03-09 13F1066, 2015-04-08 13F1077, 2015-06-30 13F1096,
  2015-08-13 13F1112, 2015-10-21 13F1134, 2015-12-08 13F1507, 2016-01-19 13F1603, 2016-03-21 13F1712, 2016-05-16 13F1808, 2016-07-18 13F1911
10.10: 2014-10-16 14A389; .1 2014-11-17 14B25; .2 2015-01-27 14C109, 2015-03-09 14C1510, 2015-03-19 14C1514; .3 2015-04-08 14D131, 2015-04-16 14D136; .4 2015-06-30 14E46; .5 2015-08-13 14F27, 2015-10-21 14F1021,
  2015-11-12 14F1505, 2015-12-11 14F1509, 2016-01-19 14F1605, 2016-03-21 14F1713, 2016-05-18 14F1808, 2016-07-18 14F1909, 2016-09-01 14F1912, 2016-10-24 14F2009, 2016-12-13 14F2109, 2017-03-27 14F2315,
  2017-05-15 14F2411, 2017-07-19 14F2511
10.11: 2015-09-30 15A284; .1 2015-10-21 15B42; .2 2015-12-08 15C50; .3 2016-01-19 15D21; .4 2016-03-21 15E65; .5 2016-05-16 15F34; .6 2016-07-18 15G31, 2016-09-01 15G1004, 2016-10-24 15G1108, 2016-12-13 15G1212,
  2017-01-17 15G1217, 2017-03-27 15G1421, 2017-05-15 15G1510, 2017-07-19 15G1611, 2017-10-31 15G17023, 2017-12-06 15G18013, 2018-01-23 15G19009, 2018-03-29 15G20015, 2018-06-01 15G21013, 2018-07-09 15G22010
10.12: 2016-09-20 16A323; .1 2016-10-24 16B2555, 2016-10-27 16B2657; .2 2016-12-13 16C67, 2016-12-14 16C68; .3 2017-01-23 16D32; .4 2017-03-27 16E195; .5 2017-05-15 16F73, 2017-06-05 16F2073; .6 2017-07-19 16G29,
  2017-10-31 16G1036, 2017-12-06 16G1114, 2018-01-23 16G1212, 2018-03-29 16G1314, 2018-06-01 16G1408, 2018-07-09 16G1510, 2018-10-30 16G1618, 2018-12-05 16G1710, 2019-01-22 16G1815, 2019-03-25 16G1917,
  2019-03-29 16G1918, 2019-05-14 16G2016, 2019-07-22 16G2127, 2019-07-29 16G2128, 2019-09-26 16G2136
10.13: 2017-09-25 17A365, 2017-10-05 17A405; .1 2017-10-31 17B48, 2017-11-29 17B1002, 2017-11-29 17B1003; .2 2017-12-06 17C88, 2017-12-06 17C89, 2018-01-08 17C205; .3 2018-01-23 17D47, 2018-02-19 17D102;
  .4 2018-03-29 17E199, 2018-04-24 17E202; .5 2018-06-01 17F77; .6 2018-07-09 17G65, 2018-07-24 17G2208, 2018-08-28 17G2307, 2018-10-30 17G3025, 2018-12-05 17G4015, 2019-01-22 17G5019, 2019-03-25 17G6029,
  2019-03-29 17G6030, 2019-05-13 17G7024, 2019-07-22 17G8029, 2019-07-29 17G8030, 2019-09-26 17G8037, 2019-10-29 17G9016, 2019-12-10 17G10021, 2020-01-28 17G11023, 2020-03-24 17G12034, 2020-05-26 17G13033,
  2020-06-01 17G13035, 2020-07-15 17G14019, 2020-09-24 17G14033, 2020-11-12 17G14042
10.14: 2018-09-24 18A391; .1 2018-10-30 18B75; .2 2018-12-05 18C54; .3 2019-01-22 18D42, 2019-02-07 18D109; .4 2019-03-25 18E226; .5 2019-05-13 18F132; .6 2019-07-22 18G84, 2019-08-01 18G87, 2019-08-26 18G95,
  2019-09-26 18G103
10.15: 2019-10-07 19A583, 2019-10-15 19A602, 2019-10-21 19A603; .1 2019-10-29 19B88; .2 2019-12-10 19C57; .3 2020-01-28 19D76; .4 2020-03-24 19E266, 2020-04-08 19E287; .5 2020-05-26 19F96, 2020-06-01 19F101;
  .6 2020-07-15 19G73, 2020-08-12 19G2021; .7 2020-09-24 19H2, 2020-10-27 19H4, 2020-11-05 19H15, 2020-12-14 19H114, 2021-02-01 19H512, 2021-02-09 19H524, 2021-04-26 19H1030, 2021-05-24 19H1217, 2021-07-21 19H1323,
  2021-09-13 19H1417, 2021-09-23 19H1419, 2021-10-25 19H1519, 2021-12-13 19H1615, 2022-01-26 19H1713, 2022-02-14 19H1715, 2022-03-14 19H1824, 2022-05-16 19H1922, 2022-07-20 19H2026
"""

# Builds that only the unpacked files named, with the date of the update that brings them; the other builds without a date are installers that Apple made anew later.
LATER = {"18G1012": "2019-10-29", "18G2022": "2019-12-10", "18G3020": "2020-01-28", "18G4032": "2020-03-24", "18G5033": "2020-05-26", "18G6020": "2020-07-15", "18G6032": "2020-09-24", "18G6042": "2020-10-01",
         "18G7016": "2020-11-12", "18G8012": "2021-02-01", "19C58": "2019-12-10", "17C2205": "2018-01-08", "17D2047": "2018-01-23", "18G8022": "2021-02-09", "18G9028": "2021-04-26", "18G9216": "2021-05-24", "18G9323": "2021-07-21", "19H2036": "2026-02-02"}
NOTES = {"17F66a": "a test build of 10.13.5, the only whole installer of it in the catalog"}

# The recovery service's one answer for each (compat/recoveries.json on the versions' branch): build, sum, bytes.
SERVICE = {
    "10.7.5": ("11G63", None, None), "10.8.5": ("12F45", "876ae66a0330eea881684e0de850df8fd43b53a02cca0a0cbddae025cfdefd1f", 457741857),
    "10.9.5": ("13F34", "4e33ed34db869189bec60dc2334573e5d5e420037fc18e7f0f4b1251a396ad6d", 493349624), "10.10.5": ("14F27", "5da421b9cac86685b5c0c2bb1ffddda43cc16a5b1d6fed4c4121e53bef4cb47e", 506538147),
    "10.11.6": ("15G31", "a1e4d6d12469aa782934941ed8490180fda02a77e3ed34a4ae6bcd99a029bf8f", 477640174), "10.12.6": ("16G29", "af3bb4ea49ffb330a66bbce511c530afc0df20e490387f08c42b62845a9f729d", 482075478)}
# The installers on Apple's support pages.
IMAGES = {
    "10.7.5": ("11G63", "2021/macos/041-7683-20210614-E610947E-C7CE-46EB-8860-D26D71F0D3EA/InstallMacOSX.dmg", 106383), "10.8.5": ("12F45", "2021/macos/031-0627-20210614-90D11F33-1A65-42DD-BBEA-E1D9F43A6B3F/InstallMacOSX.dmg", 106387),
    "10.10.5": ("14F27", "2019/cert/061-41343-20191023-02465f92-3ab5-4c92-bfe2-b725447a070d/InstallMacOSX.dmg", 102662), "10.11.6": ("15G31", "2019/cert/061-41424-20191024-218af9ec-cf50-4516-9011-228c78eda3d2/InstallMacOSX.dmg", 102662),
    "10.12.6": ("16G29", "2019/cert/061-39476-20191023-48f365f4-0015-4c41-9f44-39d3d2aca067/InstallOS.dmg", 102662)}
# Apple's updates of a recovery system alone, in the catalog of 10.9 and older.
ALONE = {"11C74": ("61/44/041-85207-A_OU0FWMNPJ2/5aa0pcncejxp2tgi6dntl2fsmtv39fpnj6", "9639be6efc86be401e56a5cb19af750cadf551beedbabce1e4fdd1cd056f8cd0", 454585521),
         "13A603": ("22/61/041-88043-A_U3JKFUBJRQ/sqlvr00cby13hmiju9ni8xsb1pyjr0hbfv", "427e16fdb46c98d0c1c9a806b8c73c939213545aba75349dc4fb404618e71f64", 481067537)}
NO_RECOVERY = "Apple's servers have no recovery system of it that we found: not in the update catalog, on the support pages or from the recovery service"
NO_FULL = "Apple's servers have no whole installer of it that we found; an update alone needs an installed system of the same line below it"


def listed():
    out = {}
    for line in re.sub(r"\n\s+", " ", BUILDS.strip()).splitlines():
        major, rest = line.split(": ", 1)
        point = ""
        for part in rest.split(";"):
            for one in part.split(","):
                words = one.split()
                if words[0].startswith("."):
                    point = words.pop(0)
                out[words[1]] = {"version": major + point, "build": words[1], "date": words[0]}
    return out


def below(name, version, target, whole):
    """The whole systems that this update goes on: a combined one on any earlier release of its line, a security or supplemental one on its own release, any other on the release before."""
    line, point = version.rsplit(".", 1) if version.count(".") == 2 else (version, "0")
    for r in whole:
        l, p = r["version"].rsplit(".", 1) if r["version"].count(".") == 2 else (r["version"], "0")
        if l != line or r["build"] in NOTES:
            continue
        if "Combo" in name:
            fits = int(p) < int(point)
        elif "SecUpd" in name or "Supp" in name:
            fits = p == point and key(r) < key(target)
        else:
            fits = int(p) == int(point) - 1
        if fits:
            yield r


def key(r):
    m = re.match(r"(\d+)([A-Z])(\d+)", r["build"])
    return [int(x) for x in r["version"].split(".")] + [0] * (3 - r["version"].count(".") - 1), int(m[1]), m[2], int(m[3])


def main(look, out):
    all_, places, updates = listed(), {}, {}
    for line in open(look, errors="replace"):
        f = line.rstrip("\n").split("|")
        if f[0] == "AT":
            places[f[1]] = {"at": int(f[2]), "length": int(f[3])}
        if f[0] == "UPD":
            updates.setdefault(f[4], []).append((f[1], int(f[2]) << 20, f[3]))
        if len(f) < 15 or f[0] != "GOT" or not re.fullmatch(r"\d+[A-Z]\d+[a-z]?", f[11]) or f[7] != "pieces-signed":
            continue
        kind, address, size, inside, sig, base, sha, version, build, installer, installer_size = f[1], f[3], int(f[4]), f[5], f[6], int(f[8]), f[9], f[10], f[11], f[13], int(f[14])
        r = all_.setdefault(build, {"version": version, "build": build, "date": LATER.get(build, "")})
        if kind == "installer":
            new = {"from": "installer", "address": address, "bytes": size, "hash": sha}
            if installer != "-":
                r["full"] = {"from": "installer", "address": installer.replace("http:", "https:"), "bytes": installer_size}
        else:
            package, member = inside.rsplit(" ", 1) if " (recovery:" not in inside else (inside.split(" (recovery:")[0], inside.rsplit(" ", 1)[1])
            package = package.split("/")[-1] if package != "-" else None
            new = {"from": "update", "address": address.replace("https://updates.cdn-apple.com/", ""), "bytes": size, "hash": sha, **({"package": package} if package else {}), "member": member}
            if sig != "signed":
                continue
        old = r.get("recovery")
        if old is None or new["bytes"] < old["bytes"]:
            r["recovery"] = new
    for r in all_.values():
        r.get("recovery", {}).update(places.get(r.get("recovery", {}).get("address"), {}))
    for build, (address, sha, size) in ALONE.items():
        all_[build]["recovery"] = {"from": "update", "address": "https://swcdn.apple.com/content/downloads/%s/RecoveryHDUpdate.pkg" % address, "bytes": size, "hash": sha, "member": "RecoveryHDMeta.dmg"}
    for version, (build, sha, size) in SERVICE.items():
        all_[build]["recovery"] = {"from": "service", **({"hash": sha, "bytes": size} if sha else {})}
    for version, (build, address, page) in IMAGES.items():
        all_[build]["full"] = {"from": "installer", "address": address, "page": "https://support.apple.com/en-us/%d" % page}
    whole = sorted((r for r in all_.values() if r.get("full", {}).get("from") == "installer"), key=key)
    for build, those in updates.items():
        r = all_.setdefault(build, {"version": those[0][2], "build": build, "date": LATER.get(build, "")})
        ways = [(size, base, address) for address, size, version in those for base in below(address.rsplit("/", 1)[1], version, r, whole)] if "full" not in r else []
        if ways:
            size, base, address = max(ways, key=lambda w: (key(w[1]), -w[0]))
            r["full"] = {"from": "updates", "base": base["version"] + "-" + base["build"], "updates": [{"address": address, "bytes": size}]}
    rows = sorted(all_.values(), key=key)
    for r in rows:
        r["arch"] = "x86_64"
        r.setdefault("recovery", {"from": "none", "why": NO_RECOVERY})
        r.setdefault("full", {"from": "none", "why": NO_FULL})
    order = ("version", "build", "date", "arch", "recovery", "full")
    with open(out, "w") as f:
        f.write('{"checked": "2026-12-29", "releases": [\n' + ",\n".join(json.dumps({**{k: r[k] for k in order}, **({"note": NOTES[r["build"]]} if r["build"] in NOTES else {})}) for r in rows) + "\n]}\n")
    versions = {r["version"] for r in rows}
    for what in ("recovery", "full"):
        have = [r for r in rows if r[what]["from"] != "none"]
        if what == "full":
            print("  of these from Apple's updates:", len([r for r in have if r[what]["from"] == "updates"]))
        print("%s: %d of %d builds, %d of %d versions" % (what, len(have), len(rows), len({r["version"] for r in have}), len(versions)))
        print("  not at all:", ", ".join(sorted(versions - {r["version"] for r in have}, key=lambda v: [int(x) for x in v.split(".")])))
    print("without a date:", [(r["version"], r["build"]) for r in rows if not r["date"]])


if __name__ == "__main__":
    main(*sys.argv[1:])
