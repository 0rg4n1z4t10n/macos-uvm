#!/usr/bin/env python3
"""join11.py BUILD KERNEL DRIVER...: joins a kernel from a build's system disk with its public interfaces only, then with these drivers and their libraries, and says what the kernel and each driver
ask of the processor beyond the architecture. Runs in the folder compat/virtualmac1 of the branch that has the disk reader and join.c. Names and numbers only, no code."""
import collections, re, struct, sys
from kexts import chosen, drivers
from look import volume
from same import entries, join, segments

SPIN = 0x14000000


def words(b, at):
    for name, (va, _, fo, fs, parts) in segments(b, at).items():
        for part, a, n, o in parts:
            if fs and (part == "__text" or name == "__TEXT_EXEC"):
                yield name + "," + part, a, struct.unpack_from(f"<{n // 4}I", b, o)


def registers(b, at):
    out = collections.Counter()
    for _, _, code in words(b, at):
        for w in code:
            if w >> 20 in (0xD51, 0xD53) and (w >> 12 & 15) in (11, 15):
                out[f"S{2 + (w >> 19 & 1)}_{w >> 16 & 7}_c{w >> 12 & 15}_c{w >> 8 & 15}_{w >> 5 & 7}{'r' if w >> 21 & 1 else 'w'}"] += 1
    return out


def main():
    build, kernel, more = sys.argv[1], sys.argv[2], sys.argv[3:]
    _, im, v = volume(build)
    have = drivers(v)
    few = [w for w in have if w.startswith("com.apple.kpi.")]
    apple = [w for w in chosen(have) if w not in more and "-" + w not in more] if "apple" in more else []
    todo, many = [w for w in more if w in have] + apple + few, []
    print("not on this disk:", [w for w in more if w not in have and w != "apple" and w[0] != "-"])
    while todo:
        w = todo.pop(0)
        if w not in many:
            many.append(w)
            todo += [x for x in have[w]["info"].get("OSBundleLibraries", {}) if x in have]
    for name, names in ("few", few), ("many", many):
        print("==", name, len(names))
        b = join(v, kernel, names, have)
        open(f"/tmp/{name}.kc", "wb").write(b)
        top = "/System/Library/Extensions/"
        print("\n".join(f"LIST {name} {n} {have[n]['path'][len(top):]}" for n in names))
        for who, at in entries(b):
            if who != "com.apple.kernel" or name == "few":
                r = registers(b, at)
                if r:
                    print("REG", who, " ".join(f"{k}:{n}" for k, n in sorted(r.items())))
    k = open("/tmp/few.kc", "rb").read()
    print({n: tuple(hex(x) for x in s[:4]) for n, s in segments(k, next(at for w, at in entries(k) if w == "com.apple.kernel")).items()})
    for t in re.findall(rb"[ -~]*(?:lock-regs|ctrr|amcc|\bioa|ktrr|apcie|cpm-impl|acc-impl|pmap-io|pmap_cs|fastipi|Unsupported|unsupported cpu)[ -~]*", k)[:80]:
        print("TEXT", t.decode()[:150])
    print("fetched", im.read >> 20, "MB")


main()
