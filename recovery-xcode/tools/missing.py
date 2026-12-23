#!/usr/bin/env python3
"""List the system libraries that Mach-O files need and a recoveryOS root lacks.

Usage: missing.py RECOVERY_ROOT RECOVERY_CACHE_MAP OUT_PREFIX NAME=PATH[:PATH...]...

Each NAME is a group of files or folders to follow (every Mach-O in a folder).
Dependencies of system libraries come from the running host's shared cache, so
run this on a full macOS of the same version. Writes OUT_PREFIX-NAME.txt with
one missing install name per line and what first needed it.
"""
import os, re, struct, subprocess, sys

root, cache_map, prefix = sys.argv[1:4]
MAGIC64, FAT, FAT64 = 0xFEEDFACF, 0xCAFEBABE, 0xCAFEBABF
LOAD = {0xC: "", 0x80000018: "weak", 0x8000001F: "", 0x23 | 0x80000000: ""}


def host_graph():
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


for spec in sys.argv[4:]:
    group, paths = spec.split("=", 1)
    missing, unresolved, done, queue = {}, {}, set(), []
    for top in paths.split(":"):
        for p in files(top):
            queue.append((p, p, []))
    n = 0
    while queue:
        path, why, inherited = queue.pop()
        if path in done:
            continue
        done.add(path)
        info = macho(path)
        if not info:
            continue
        n += 1
        kind, libs, rpaths = info
        here = os.path.dirname(path)
        exe = here if kind == 2 else None
        rp = [r.replace("@loader_path", here).replace("@executable_path", exe or here) for r in rpaths] + inherited
        for name, weak in libs:
            if name.startswith("/") and not os.path.exists(name) or name.startswith(("/usr/lib/", "/System/")):
                sys_queue = [(norm(name), weak)]
                while sys_queue:
                    lib, w = sys_queue.pop()
                    if ("sys", lib) in done:
                        continue
                    done.add(("sys", lib))
                    if lib not in have and not os.path.exists(root + lib):
                        if lib in graph or os.path.exists(lib):
                            missing[lib] = (os.path.basename(path), w)
                        elif not w:
                            unresolved[lib] = os.path.basename(path)
                    for dep, dw in graph.get(lib, []):
                        sys_queue.append((norm(dep), w or dw))
                continue
            cand = [name]
            if name.startswith("@rpath/"):
                cand = [os.path.join(r, name[7:]) for r in rp]
            elif name.startswith("@"):
                cand = [name.replace("@loader_path", here).replace("@executable_path", exe or here)]
            hit = next((c for c in cand if os.path.exists(c)), None)
            if hit:
                queue.append((os.path.realpath(hit), path, rp))
            elif name.startswith("@rpath/") and norm("/usr/lib/swift/" + name[7:]) in graph:
                lib = "/usr/lib/swift/" + name[7:]
                if lib not in have:
                    missing[lib] = (os.path.basename(path), weak)
            elif not weak:
                unresolved[name] = os.path.basename(path)
    with open("%s-%s.txt" % (prefix, group), "w") as f:
        for lib, (by, w) in sorted(missing.items()):
            f.write("%s\t%s\t%s\n" % (lib, by, w))
    hard = [l for l, (_, w) in missing.items() if not w]
    print("== %s: %d Mach-O files, %d system libraries missing in recovery (%d not only weakly linked), %d unresolved" %
          (group, n, len(missing), len(hard), len(unresolved)))
    for u, by in sorted(unresolved.items())[:15]:
        print("   unresolved %s (%s)" % (u, by))
