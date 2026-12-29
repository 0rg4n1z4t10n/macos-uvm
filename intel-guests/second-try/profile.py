"""profile.py PROFILE KERNEL_SYMBOLS LOG [FROM_MS TO_MS]: what UVM_VMM_ENGINE_PROFILE wrote, in words.

KERNEL_SYMBOLS has "address name" lines in order (llvm-nm -n of the kernel), LOG the "MAP from to file" lines of guest/full.
"""
import bisect
import collections
import sys

IDLE = ("machine_idle", "_machine_idle", "acpi_idle", "_acpi_idle", "cpu_idle", "pmCPUHalt")


def table(rows):
    rows.sort()
    return [r[0] for r in rows], rows


def main():
    profile, symbols, log = sys.argv[1:4]
    first, last = (int(a) for a in sys.argv[4:6]) if len(sys.argv) > 5 else (0, 1 << 60)
    starts, names = table([(int(a, 16), n) for a, n in (line.split()[:2] for line in open(symbols))])
    maps = []
    for line in open(log, errors="replace"):
        at = line.find("MAP 0x")
        if at >= 0:
            _, a, b, name = line[at:].split(None, 3)
            maps.append((int(a, 16), int(b, 16), name.strip().rsplit("/", 1)[-1]))
    froms, maps = table(maps)

    def name(address):
        if address >> 47:
            i = bisect.bisect_right(starts, address) - 1
            return names[i][1] if i >= 0 and address - starts[i] < 1 << 20 else "kernel?"
        i = bisect.bisect_right(froms, address) - 1
        if i >= 0 and address < maps[i][1]:
            return maps[i][2]
        return "own code" if address < 0x7FFF00000000 else "library?"

    kinds, functions, stacks, spaces, times = (collections.Counter() for _ in range(5))
    total = idle = 0
    for line in open(profile):
        f = line.split()
        if len(f) < 4 or not first <= int(f[0]) < last:
            continue
        total += 1
        chain = [int(a, 16) for a in f[3:]]
        words = [name(a) for a in chain]
        if any(w.lstrip("_") in [i.lstrip("_") for i in IDLE] for w in words[:3]):
            idle += 1
            continue
        kernel = chain[0] >> 47 != 0
        kinds["kernel" if kernel else "programs"] += 1
        functions[words[0]] += 1
        if kernel:
            stacks[" < ".join(words[:5])] += 1
        spaces[f[2]] += 1
        times[int(f[0]) // 250 * 250, "kernel" if kernel else "programs"] += 1
    busy = total - idle
    print(f"{total} samples, {idle} idle, {busy} at work:", ", ".join(f"{k} {v * 100 // max(busy, 1)} %" for k, v in kinds.most_common()))
    for title, counter, n in (("where", functions, 40), ("kernel, with callers", stacks, 30), ("address spaces", spaces, 15)):
        print(f"\n{title}")
        for k, v in counter.most_common(n):
            print(f"{v * 100 / max(busy, 1):6.1f} %  {k}")
    print("\nms: kernel, programs (samples)")
    for at in sorted({t for t, _ in times}):
        print(at, times[at, "kernel"], times[at, "programs"])


main()
