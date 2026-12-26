#!/usr/bin/env python3
"""List the system libraries that Mach-O files need and a recoveryOS root lacks.

Usage: missing.py RECOVERY_ROOT RECOVERY_CACHE_MAP OUT_PREFIX NAME=PATH[:PATH...]...

Each NAME is a group of files or folders to follow (every Mach-O in a folder).
Dependencies of system libraries come from the running host's shared cache, so
run this on a full macOS of the same version. Writes OUT_PREFIX-NAME.txt with
one missing install name per line and what first needed it.
"""
import json, os, re, struct, subprocess, sys

root, cache_map, prefix = sys.argv[1:4]
MAGIC64, FAT, FAT64 = 0xFEEDFACF, 0xCAFEBABE, 0xCAFEBABF
LOAD = {0xC: "", 0x80000018: "weak", 0x8000001F: "", 0x23 | 0x80000000: ""}


def host_graph(cache="host-graph.json"):
    if os.path.exists(cache):
        return json.load(open(cache))
    graph, cur = {}, None
    out = subprocess.run(["dyld_info", "-all_dyld_cache", "-linked_dylibs"], capture_output=True, text=True).stdout
    if not out.strip():
        out = subprocess.run(["dyld_info", "-all_dyld_cache", "-dependents"], capture_output=True, text=True).stdout
    for line in out.splitlines():
        m = re.match(r"^(/\S.*?) \[.*\]:$", line)
        if m:
            cur = graph.setdefault(m.group(1), [])
            continue
        m = re.match(r"^\s+(.*?)\s*(/\S.*|@\S.*)$", line)
        if m and cur is not None:
            cur.append((m.group(2).strip(), "weak" if "weak" in m.group(1) else ""))
    json.dump(graph, open(cache, "w"))
    return graph


def slices(f):
    f.seek(0)
    head = f.read(8)
    if len(head) < 8:
        return None
    be = struct.unpack(">II", head)
    if be[0] in (FAT, FAT64) and be[1] < 32:
        for _ in range(be[1]):
            if be[0] == FAT:
                cpu, _, off, _, _ = struct.unpack(">IIIII", f.read(20))
            else:
                cpu, _, off, _, _, _ = struct.unpack(">IIQQII", f.read(32))
            if cpu == 0x01000007:
                return off
        return None
    return 0 if struct.unpack("<I", head[:4])[0] == MAGIC64 else None


def macho(path):
    try:
        with open(path, "rb") as f:
            off = slices(f)
            if off is None:
                return None
            f.seek(off)
            magic, cpu, _, kind, ncmds, size, _, _ = struct.unpack("<IIIIIIII", f.read(32))
            if magic != MAGIC64 or cpu != 0x01000007:
                return None
            data = f.read(size)
    except OSError:
        return None
    libs, rpaths, p = [], [], 0
    for _ in range(ncmds):
        cmd, n = struct.unpack_from("<II", data, p)
        if cmd in LOAD or cmd == 0x8000001C:
            s = struct.unpack_from("<I", data, p + 8)[0]
            name = data[p + s:p + n].split(b"\0")[0].decode()
            (rpaths if cmd == 0x8000001C else libs).append(name if cmd == 0x8000001C else (name, LOAD[cmd]))
        p += n
    return kind, libs, rpaths


def files(path):
    if not os.path.isdir(path):
        yield os.path.realpath(path)
        return
    seen = set()
    for d, _, names in os.walk(path):
        for n in names:
            p = os.path.realpath(os.path.join(d, n))
            if p not in seen and os.path.isfile(p):
                seen.add(p)
                yield p


graph = host_graph()
print("host shared cache: %d libraries" % len(graph))
have = {l.strip() for l in open(cache_map, errors="replace") if l.startswith("/")}
print("recovery shared cache: %d libraries" % len(have))
alias = {}


def norm(name):
    if name in graph or name in have:
        return name
    if name not in alias:
        real = os.path.realpath(name)
        m = re.match(r"^(.*/([^/]+)\.framework)/(\2)$", name)
        hit = next((g for g in graph if m and g.startswith(m.group(1) + "/Versions/") and g.endswith("/" + m.group(2))), None)
        alias[name] = real if real in graph else hit or name
    return alias[name]


XRP = [r for r in os.environ.get("EXTRA_RPATHS", "").split(":") if r]


def follow(paths, weak_too):
    """Every system library reached from the files in paths, and by what."""
    need, unresolved, done, n = {}, {}, set(), 0
    queue = [(p, []) for top in paths.split(":") for p in files(top)]
    system = []
    while queue:
        path, inherited = queue.pop()
        if path in done:
            continue
        done.add(path)
        info = macho(path)
        if not info:
            continue
        n += 1
        kind, libs, rpaths = info
        here = os.path.dirname(path)
        rp = [r.replace("@loader_path", here).replace("@executable_path", here) for r in rpaths] + inherited
        for name, weak in libs:
            if weak and not weak_too:
                continue
            if name.startswith("@"):
                tail = name.split("/", 1)[1]
                cand = [os.path.join(r, tail) for r in rp + XRP] if name.startswith("@rpath/") else [os.path.join(here, tail)]
                hit = next((c for c in cand if os.path.exists(c)), None)
                if hit:
                    queue.append((os.path.realpath(hit), rp))
                elif "/usr/lib/swift/" + tail in graph:
                    system.append(("/usr/lib/swift/" + tail, path))
                elif not weak:
                    unresolved[name] = os.path.basename(path)
            elif os.path.exists(name) and norm(name) not in graph:
                queue.append((os.path.realpath(name), rp))
            else:
                system.append((norm(name), path))
    while system:
        lib, by = system.pop()
        if lib in need:
            continue
        need[lib] = os.path.basename(by)
        for dep, weak in graph.get(lib, []):
            if weak_too or not weak:
                system.append((norm(dep), lib))
    return need, unresolved, n


for spec in sys.argv[4:]:
    group, paths = spec.split("=", 1)
    out = {}
    for weak_too in (False, True):
        need, unresolved, n = follow(paths, weak_too)
        out[weak_too] = {l: by for l, by in need.items() if l not in have and not os.path.exists(root + l)}
        if not weak_too:
            total, lost = len(need), unresolved
    with open("%s-%s.txt" % (prefix, group), "w") as f:
        for lib, by in sorted(out[True].items()):
            f.write("%s\t%s\t%s\n" % (lib, "needed" if lib in out[False] else "optional", out[False].get(lib, by)))
    print("== %s: %d Mach-O files need %d system libraries, %d of them not in recovery; %d more are optional (weak links); %d unresolved %s" %
          (group, n, total, len(out[False]), len(out[True]) - len(out[False]), len(lost), sorted(lost.items())[:4]))
