"""where.py SAMPLES MONITOR_SYMBOLS KERNEL_SYMBOLS [FROM_MS TO_MS [PROCESSOR]]: what UVM_VMM_ENGINE_SAMPLES wrote (engine/where.h), in words.

MONITOR_SYMBOLS is llvm-nm -n of the monitor's Mach-O, KERNEL_SYMBOLS of the guest's kernel.
"""
import bisect
import collections
import sys

CALLS = {1: "translate", 2: "store onto code", 3: "address unmapped", 6: "device memory", 7: "port", 11: "halted", 12: "interrupt line", 14: "message to a processor", 15: "stopped to look",
         16: "address space reused", 18: "note", 20: "wait for a lock", 21: "parked", 22: "table emptied", 23: "jump by lookup", 26: "wake a processor", 27: "addresses unmapped", 99: "sample", 98: "timer or kick"}


def symbols(path):
    rows = sorted((int(f[0], 16), f[-1]) for f in (line.split() for line in open(path)) if len(f) >= 2 and f[0] != "U")
    return [r[0] for r in rows], [r[1].removeprefix("_") for r in rows]


def name(table, address):
    i = bisect.bisect_right(table[0], address) - 1
    return table[1][i] if i >= 0 else "?"


def kind(word):
    if word & 0x3B000000 == 0x39000000 or word & 0x3B200C00 == 0x38000000 or word & 0x3B000000 == 0x38000000:
        return "load" if word >> 22 & 3 else "store"
    if word & 0x3A000000 == 0x28000000:
        return "pair"
    if word & 0x3F000000 == 0x08000000:
        return "ordered or exclusive"
    if word & 0x7C000000 == 0x14000000 or word & 0xFF000010 == 0x54000000 or word & 0x7E000000 in (0x34000000, 0x36000000):
        return "branch"
    if word & 0xFE000000 == 0xD6000000:
        return "jump by register"
    if word & 0xFFF00000 == 0xD5300000 or word & 0xFFF00000 == 0xD5100000:
        return "system register"
    if word & 0xFFE0001F == 0xD4000001:
        return "svc"
    if word & 0x0E000000 == 0x0E000000:
        return "vector or float"
    return "whole numbers"


def main():
    samples, monitor, kernel = sys.argv[1], symbols(sys.argv[2]), symbols(sys.argv[3])
    first, last = (int(a) for a in sys.argv[4:6]) if len(sys.argv) > 5 else (0, 1 << 60)
    only = sys.argv[6] if len(sys.argv) > 6 else None
    kinds, host, mon, callers, stubs, words, begins, deep, blocks = (collections.Counter() for _ in range(9))
    halted = total = 0
    for line in open(samples, errors="replace"):
        f = line.split()
        if len(f) < 4 or not f[0].isdigit() or not first <= int(f[0]) < last or only not in (None, f[1]):
            continue
        total += 1
        k = f[2]
        if k == "H":
            if f[3] == "11":
                halted += 1
                continue
            kinds["outside the VM"] += 1
            host[CALLS.get(int(f[3]), f[3])] += 1
        elif k == "M":
            here = name(monitor, 0xF00000000000 + int(f[3], 16))
            kinds["the monitor"] += 1
            mon[here] += 1
            callers[here + " < " + name(monitor, (0xF00000000000 + int(f[4], 16)) & (1 << 64) - 1)] += 1
        elif k == "S":
            kinds["stubs"] += 1
            stubs[name(monitor, 0xF00000400000 + int(f[3], 16))] += 1
        elif k == "C" and len(f) > 6:
            rip = int(f[5], 16)
            whose = "the kernel's code" if rip >> 47 else "programs' code"
            kinds[whose] += 1
            words[whose + ", " + kind(int(f[4], 16))] += 1
            if int(f[6]) < 3:
                begins[whose] += 1
            if rip >> 47:
                deep[name(kernel, rip)] += 1
            blocks[f[5]] += 1
        else:
            kinds["elsewhere"] += 1
    busy = max(total - halted, 1)
    print(f"{total} samples, {halted} halted, {busy} at work")
    for title, counter, n in (("in all", kinds, 9), ("outside", host, 12), ("monitor", mon, 25), ("monitor, with callers", callers, 25), ("stubs", stubs, 12), ("instructions", words, 24),
                              ("at a block's first three words", begins, 2), ("kernel", deep, 30), ("blocks", blocks, 12)):
        print(f"\n{title}")
        for k, v in counter.most_common(n):
            print(f"{v * 100 / busy:6.1f} %  {k}")


if __name__ == "__main__":
    main()
