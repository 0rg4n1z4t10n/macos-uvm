#!/usr/bin/env python3
"""diff11.py dump BUILD FILE OUT: the functions of a driver (PATH.kext/Contents/MacOS/NAME) or of a system library, each as a list of what it does, without addresses.
diff11.py OLD NEW [PATTERN [LINES]]: which functions two such lists have in common, and how much of each differs; for those that match PATTERN, the first LINES differences."""
import difflib, json, re, sys


def listing(names, starts, base, code, outside, held):
    from capstone import CS_ARCH_ARM64, CS_MODE_ARM, Cs
    md, out = Cs(CS_ARCH_ARM64, CS_MODE_ARM), {}
    md.skipdata = True
    starts = [a for a in starts if base <= a < base + len(code)]
    for i, a in enumerate(starts):
        end = starts[i + 1] if i + 1 < len(starts) else base + len(code)
        page, lines = {}, []
        for x in md.disasm(code[a - base:end - base], a):
            r = re.sub(r"[\[\]!]", "", x.op_str).split(", ")
            if x.mnemonic in ("adrp", "adr"):
                page[r[0]] = int(r[1][1:], 16)
                continue
            if x.mnemonic in ("add", "ldr", "ldrsw", "ldrb", "str") and len(r) > 1 and r[1] in page and (len(r) < 3 or r[2][0] == "#"):
                at = page[r[1]] + (int(r[2][1:], 16) if len(r) > 2 else 0)
                lines.append("%s %s, %s" % (x.mnemonic, r[0], held(at)))
                if x.mnemonic == "add":
                    page[r[0]] = at
                elif x.mnemonic != "str":
                    page.pop(r[0], None)
                continue
            page.pop(r[0], None)
            if x.mnemonic[0] == "b" and r[0][:1] == "#" and x.mnemonic not in ("brk",):
                t = int(r[0][1:], 16)
                lines.append("%s %s" % (x.mnemonic, "+" if a <= t < end else outside(t)))
            elif x.mnemonic in ("cbz", "cbnz", "tbz", "tbnz"):
                lines.append("%s %s, +" % (x.mnemonic, ", ".join(r[:-1])))
            else:
                lines.append("%s %s" % (x.mnemonic, x.op_str))
        out[names[a]] = lines
    return out


def dump(build, path):
    sys.argv = ["x", build]
    if ".kext/" in path or ".bundle/" in path:
        import near11
        d = near11.Driver(path)
        va, at, size, _ = max((s for s in d.segments if s[3] == "__TEXT_EXEC"), default=None) or next(s for s in d.segments if s[3] == "__TEXT")
        starts = sorted(a for a in d.names if va <= a < va + size)
        return listing(d.names, starts, va, d.b[at:at + size], d.target, lambda p: d.held(p) or d.names.get(p) or "data")
    from look import volume
    lib11 = {"__name__": "lib11"}
    exec(open("lib11.py").read().split("\n_, im, v = volume")[0], lib11)
    l = lib11["Library"](lib11["Held"](volume(build)[2], "/System/Library/dyld/dyld_shared_cache_arm64e"), path)
    base, code = l.section("__TEXT,__text")

    def held(p):
        if p in l.names:
            return l.names[p]
        for va, size, name in l.sections:
            if va <= p < va + size:
                return repr(l.c.text(l.place(p))[:60]) if "string" in name else name
        return "outside"
    return listing(l.names, l.starts, base, code, lambda t: l.names.get(t, "outside"), held)


if sys.argv[1] == "dump":
    build, path, out = sys.argv[2:5]
    f = dump(build, path)
    json.dump(f, open(out, "w"))
    print(build, path.split("/")[-1], len(f), "functions")
    sys.exit()
old, new = (json.load(open(p)) for p in sys.argv[1:3])
want, most = (sys.argv[3:4] or [None])[0], int((sys.argv[4:5] or ["12"])[0])
gone, come = sorted(set(old) - set(new)), sorted(set(new) - set(old))
changed = [n for n in old if n in new and old[n] != new[n]]
if not want:
    print(len(old), "and", len(new), "functions,", len(old) - len(gone) - len(changed), "the same")
    print("only in the old:", *gone, sep="\n  ")
    print("only in the new:", *come, sep="\n  ")
    print("changed:")
    for n in changed:
        s = difflib.SequenceMatcher(None, old[n], new[n], False)
        print("  %3d%% alike, %d and %d: %s" % (100 * s.ratio(), len(old[n]), len(new[n]), n))
    sys.exit()
for n in sorted(set(old) | set(new)):
    if not re.search(want, n) or old.get(n) == new.get(n):
        continue
    print("##", n, len(old.get(n, [])), len(new.get(n, [])))
    d = [x for x in difflib.unified_diff(old.get(n, []), new.get(n, []), lineterm="", n=0) if x[:2] not in ("--", "++", "@@")]
    print("\n".join("  " + x[:110] for x in d[:most]))
