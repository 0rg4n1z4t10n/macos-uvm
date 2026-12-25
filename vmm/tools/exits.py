#!/usr/bin/env python3
"""What each stage of one start waits for, by the exits of the processor that is busiest in each 10 ms: exits.py LOG [MS_PER_EXIT]

LOG is what vmm/kernel/trace.sh leaves in log/trace-N without the endings, with .txt and .prof.json.gz. A processor that is busy beside
the path counts too, so "ports" while the clock chip is read is more than the start waits for. MS_PER_EXIT defaults to the time per exit
in the slices with the most exits (their lower quartile), where nearly nothing else happens."""
import collections, gzip, json, re, sys

KINDS = [("first touch", "pages"), ("timer", "timer"), ("ICR", "interrupts"), ("EOI", "interrupts"), ("IOAPIC", "interrupts")]
SUMS = {"guest", "profiler", "host interrupt", "EPT violation", "I/O port", "HLT"}


def kind(name):
    if name in SUMS or name.startswith("CPUID 0x"):
        return None
    for part, k in KINDS:
        if part in name:
            return k
    return "ports" if name.startswith("port ") else "cpuid" if name == "CPUID" else "other"


log = sys.argv[1]
with gzip.open(log + ".prof.json.gz", "rt") as f:
    prof = json.load(f)
text = open(log + ".txt").read()
t0 = float(text.split("\n")[0])
if abs(prof["epoch"] / 1e9 - t0) > 60:
    sys.exit("the .txt is from another start")
marks = {m[1]: int(m[0]) / 1e6 for m in re.findall(r"mark +(\d+) us .*\) (.*)", text)}
guest = {k: float(v) for k, v in re.findall(r"(\S+) ([\d.]+)", text[text.index("\nstart "):])}
host = {k: float(v) - t0 for k, v in re.findall(r"^(python|end) ([\d.]+)$", text, re.M)}
shift = prof["epoch"] / 1e9 - t0
bins = collections.defaultdict(lambda: collections.defaultdict(lambda: [0, None, collections.Counter()]))
dear = []
for begin, end, cpu, kinds in prof["slices"]:
    x, y = begin / 1e9 + shift, end / 1e9 + shift
    n, ns = sum(k[2] for k in kinds if k[0] == "guest"), sum(k[3] for k in kinds if k[0] == "guest")
    if n >= 60:
        dear.append(ns / n / 1e6)
    t = int(x * 100)
    while t / 100 < y:
        part = max(0, min(y, (t + 1) / 100) - max(x, t / 100)) / max(y - x, 1e-9)
        c = bins[t][cpu]
        for name, _, count, spent in kinds:
            if name == "guest":
                c[0] += part * spent / 1e6
            c[2][name] += part * count
        t += 1
cost = float(sys.argv[2]) if len(sys.argv) > 2 else sorted(dear)[len(dear) // 4]
first = min(b for b, _, _, _ in prof["slices"]) / 1e9 + shift
stages = [(first, "kernel to process 1"), (first + guest["process-1"], "process 1 to its main"), (first + guest["init"], "to the agent"),
          (first + guest["start"], "agent to ready"), (host["python"], "the command"), (host["end"], None)]
print("%.3f ms an exit; the VMM until the kernel starts: %d ms" % (cost, marks["hand-over"] * 1e3))
for (a, name), (b, _) in zip(stages, stages[1:]):
    exits, busy = collections.Counter(), 0
    for t in bins:
        if a <= t / 100 + 0.005 < b:
            most = max(bins[t].values(), key=lambda c: c[0])
            busy += min(10, most[0])
            for k, n in most[2].items():
                if kind(k):
                    exits[kind(k)] += n
    out = sum(exits.values()) * cost
    print("%-22s %4d ms | %s | computing %d | nobody busy %d" % (name, (b - a) * 1e3,
          ", ".join("%s %d = %d" % (k, n, n * cost) for k, n in exits.most_common()), busy - out, (b - a) * 1e3 - busy))
