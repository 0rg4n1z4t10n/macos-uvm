#!/usr/bin/env python3
"""Compare a layer's files with what the recovery base holds.

analyze.py [--json FILE] BASE DIR [NAME]

BASE is layers/base/BUILD: BASE-missing.txt lists Apple's libraries that recovery lacks (from the logs of the Xcode and
runner sessions), BASE-seen.txt those that programs known to run there use, BASE-commands.txt the commands with + or -.
Reads Mach-O files itself, so it runs anywhere.
"""
import argparse, collections, json, os, re, stat, struct

ap = argparse.ArgumentParser()
ap.add_argument("--json")
ap.add_argument("base")
ap.add_argument("dir")
ap.add_argument("name", nargs="?")
a = ap.parse_args()

CPU = {0x01000007: "x86_64", 0x0100000C: "arm64", 7: "i386"}
LOAD = {0xC: "", 0x80000018: "weak", 0x8000001F: "", 0x80000023: "", 0x20: "lazy"}


def lines(suffix):
    try:
        with open("%s-%s.txt" % (a.base, suffix)) as f:
            return [l.strip() for l in f if l.strip() and l[0] != "#"]
    except FileNotFoundError:
        return []


missing, seen = set(lines("missing")), set(lines("seen"))
commands = {l[1:].strip(): l[0] == "+" for l in lines("commands")}


def short(path):
    """/System/Library/Frameworks/X.framework/Versions/A/X is X.framework, /usr/lib/libz.1.dylib is libz.1.dylib."""
    found = re.findall(r"([A-Za-z0-9_]+\.framework)/", path + "/")
    return found[-1] if found and not path.endswith(".dylib") else os.path.basename(path)


def slices(data):
    if len(data) < 32:
        return
    magic, n = struct.unpack_from(">II", data)
    if magic in (0xCAFEBABE, 0xCAFEBABF) and n < 20:
        for i in range(n):
            if magic == 0xCAFEBABE:
                cpu, _, off, size, _ = struct.unpack_from(">IIIII", data, 8 + 20 * i)
            else:
                cpu, _, off, size, _, _ = struct.unpack_from(">IIQQII", data, 8 + 32 * i)
            yield CPU.get(cpu, hex(cpu)), data[off:off + size]
    elif struct.unpack_from("<I", data)[0] in (0xFEEDFACF, 0xFEEDFACE):
        yield CPU.get(struct.unpack_from("<I", data, 4)[0], "?"), data


def signature(data, off):
    """(kind, team, hardened, entitlements) of an embedded signature."""
    if struct.unpack_from(">I", data, off)[0] != 0xFADE0CC0:
        return "none", "", False, []
    kind, team, hard, ent = "adhoc", "", False, []
    for i in range(struct.unpack_from(">I", data, off + 8)[0]):
        slot, o = struct.unpack_from(">II", data, off + 12 + 8 * i)
        magic, size = struct.unpack_from(">II", data, off + o)
        if magic == 0xFADE0C02 and slot == 0:
            version, flags = struct.unpack_from(">II", data, off + o + 8)
            hard = bool(flags & 0x10000)
            if version >= 0x20200:
                t = struct.unpack_from(">I", data, off + o + 48)[0]
                if t:
                    team = data[off + o + t:data.index(b"\0", off + o + t)].decode()
        elif magic == 0xFADE0B01 and size > 8:
            kind = "developer"
        elif magic == 0xFADE7171:
            ent = re.findall(rb"<key>([^<]+)</key>", data[off + o:off + o + size])
    return kind, team, hard, [e.decode() for e in ent]


def macho(data):
    magic, _, _, kind, ncmds = struct.unpack_from("<IIIII", data)
    p = 32 if magic == 0xFEEDFACF else 28
    info = {"kind": kind, "libs": [], "rpaths": [], "minos": "", "sign": ("none", "", False, [])}
    for _ in range(ncmds):
        cmd, n = struct.unpack_from("<II", data, p)
        if cmd in LOAD or cmd == 0x8000001C:
            s = struct.unpack_from("<I", data, p + 8)[0]
            name = data[p + s:p + n].split(b"\0")[0].decode()
            if cmd == 0x8000001C:
                info["rpaths"].append(name)
            else:
                info["libs"].append((name, LOAD[cmd]))
        elif cmd in (0x24, 0x32):
            v = struct.unpack_from("<I", data, p + (8 if cmd == 0x24 else 12))[0]
            info["minos"] = "%d.%d" % (v >> 16, v >> 8 & 255)
        elif cmd == 0x1D:
            info["sign"] = signature(data, struct.unpack_from("<I", data, p + 8)[0])
        p += n
    return info


arch = collections.defaultdict(lambda: {"programs": 0, "libraries": 0, "minos": (0, 0), "needs": {}, "unresolved": {}, "sign": collections.Counter()})
interpreters, wants, dyld, total, files = {}, {}, [], 0, 0
names = collections.defaultdict(list)
todo = []
for d, dirs, fs in os.walk(a.dir):
    for f in fs:
        p = os.path.join(d, f)
        st = os.lstat(p)
        rel = os.path.relpath(p, a.dir)
        if "dyld" in rel.lower():
            dyld.append(rel)
        names[f].append(rel)
        if not stat.S_ISREG(st.st_mode):
            continue
        files += 1
        total += (st.st_size + 4095) // 4096 * 4096
        with open(p, "rb") as h:
            head = h.read(4)
            if head[:2] == b"#!":
                line = (head + h.readline(200)).split(b"\n")[0][2:].decode(errors="replace").split()
                if line:
                    prog = next((w for w in line[1:] if not w.startswith("-") and "=" not in w), line[0]) if line[0].endswith("/env") else line[0]
                    interpreters.setdefault(prog, []).append(rel)
            elif head in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf", b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe"):
                todo.append((p, rel))
            else:
                continue
        if st.st_mode & 0o111 or todo and todo[-1][0] == p:
            with open(p, "rb") as h:
                for m in set(re.findall(rb"/(?:usr/(?:s?bin|libexec)|s?bin)/[a-zA-Z0-9_.+-]+", h.read())):
                    wants.setdefault(m.decode(), []).append(rel)

for p, rel in todo:
    with open(p, "rb") as h:
        data = h.read()
    for name, part in slices(data):
        try:
            i = macho(part)
        except (struct.error, ValueError):
            continue
        r = arch[name]
        r["programs" if i["kind"] == 2 else "libraries"] += 1
        if i["kind"] not in (2, 6, 8):
            continue
        r["minos"] = max(r["minos"], tuple(int(x) for x in (i["minos"] or "0.0").split(".")))
        kind, team, hard, _ = i["sign"]
        r["sign"][" ".join(x for x in (kind, team, "hardened" if hard else "") if x)] += 1
        for lib, weak in i["libs"]:
            if lib.startswith(("/usr/lib/", "/System/")):
                old = r["needs"].get(lib)
                if old is None or old[0] and not weak:
                    r["needs"][lib] = (weak, rel)
            elif lib.startswith("@"):
                if os.path.basename(lib) not in names:
                    r["unresolved"][lib] = (weak, rel)
            else:
                r["unresolved"][lib] = (weak, rel)

name = a.name or os.path.basename(os.path.abspath(a.dir))
print("== %s: %.0f MB in %d files" % (name, total / 1e6, files))
out = {"name": name, "mb": round(total / 1e6), "files": files, "arch": {}}
for n, r in sorted(arch.items()):
    needs = collections.defaultdict(list)
    for lib, (weak, by) in sorted(r["needs"].items()):
        s = short(lib)
        state = "missing" if s in missing else "seen" if s in seen else "unknown"
        needs[state + (" (optional)" if weak else "")].append((s, by))
    out["arch"][n] = {k: [s for s, _ in v] for k, v in needs.items()} | {"minos": "%d.%d" % r["minos"], "sign": dict(r["sign"]),
                                                                         "programs": r["programs"], "unresolved": sorted(r["unresolved"])}
    print("-- %s: %d programs, %d libraries, needs macOS %d.%d, %d of Apple's libraries" % (n, r["programs"], r["libraries"], *r["minos"], len(r["needs"])))
    print("   signed: " + ", ".join("%s (%d)" % x for x in r["sign"].most_common(6)))
    for k in ("missing", "missing (optional)", "missing (lazy)", "unknown", "unknown (optional)"):
        if needs[k]:
            print("   %s: %s" % (k, ", ".join("%s < %s" % (s, by) for s, by in needs[k][:40])))
    for lib, (weak, by) in sorted(r["unresolved"].items())[:15]:
        print("   not found in the layer: %s %s < %s" % (lib, weak, by))
bad = {i: v for i, v in interpreters.items() if commands.get(os.path.basename(i)) is False or os.path.basename(i) not in commands and i.startswith("/")}
out["interpreters"] = {k: len(v) for k, v in interpreters.items()}
for i, v in sorted(bad.items(), key=lambda x: -len(x[1]))[:15]:
    print("   script needs %s: %d files, such as %s" % (i, len(v), v[0]))
lack = {c: v for c, v in wants.items() if commands.get(os.path.basename(c)) is not True}
out["commands"] = {c: v[0] for c, v in lack.items()}
for state, word in ((False, "recovery lacks"), (None, "not known")):
    l = sorted(c for c in lack if commands.get(os.path.basename(c)) is state)
    if l:
        print("   named inside, %s: %s" % (word, ", ".join("%s < %s" % (c, lack[c][0]) for c in l[:25])))
if dyld:
    print("   uvm push would refuse %d paths with dyld in them: %s" % (len(dyld), ", ".join(dyld[:5])))
out["dyld"] = dyld
if a.json:
    with open(a.json, "w") as f:
        json.dump(out, f, indent=1)
