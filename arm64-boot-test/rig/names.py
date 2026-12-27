"""Names for addresses from a report: names.py DIR < lines of "KERNEL ADDRESS...", where KERNEL is where that boot had its kernel."""
import bisect, sys

kexts, base = [], 0
for line in open(f"{sys.argv[1]}/layout.txt"):
    k, *v = line.split()
    if k == "kext": kexts.append((int(v[0], 16), int(v[1], 16), v[2].replace("com.apple.", "")))
    if k == "kc_va": base = int(v[0], 16)
syms = sorted((int(a, 16), n[1:].strip()) for a, n in (l.split(None, 1) for l in open(f"{sys.argv[1]}/symbols.txt", errors="replace") if " " in l))
addrs = [a for a, _ in syms]
for line in sys.stdin:
    if not line.strip(): print(); continue
    kernel, *rest = line.split()
    for a in rest:
        if a.startswith("+"):
            va = next(lo for lo, _, n in kexts if n == "kernel") + int(a[1:], 16)
            i, j = bisect.bisect_right(addrs, va), bisect.bisect_left(addrs, va + 0x1000)
            print(f"  kernel{a}:", *[n for _, n in syms[max(0, i - 1):min(j, i + 14)]])
            continue
        va = int(a, 16) - int(kernel, 16) + base
        who = next((n for lo, hi, n in kexts if lo <= va < hi), "?")
        i = bisect.bisect_right(addrs, va) - 1
        print(f"  {who} {syms[i][1]}+{va - addrs[i]:#x}")
