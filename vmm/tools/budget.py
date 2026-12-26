#!/usr/bin/env python3
"""Where the time of one start goes, along the path that decides its end.

  budget.py LOG [--tree MS] [--path MS] [--end T] [--from T] [--to T]

LOG is what vmm/kernel/trace.sh leaves in log/trace-N without the endings: .txt (the host's times and the VMM's marks), .prof.json.gz
(kprof.py --dump) and .kt.xz (ktpack.py). Without .kt.xz there are only the samples.

The path is followed backwards from the end of the first command. While a thread runs, the time is its own. When it was runnable but not
running, it waited for a processor. When it was blocked, the path goes on with whoever woke it, at that moment; if that was an interrupt,
the time since the thread blocked was a wait for a device or a timer, and the path goes on before the wait, with whichever thread of the
chain blocked last, since that one asked for it. Before the kernel records
anything, there is only the first processor.

Kinds: run (guest code), vmm (our VMM worked on an exit), cpu (runnable, not running), disk (from a request to its interrupt), device, timer.
"""
import argparse, bisect, collections, gzip, json, os, re, struct, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import ktpack

SCHED, HANDOFF, RUNNABLE, IDLE, BLOCK, WAIT = 0x01400000, 0x01400008, 0x01400018, 0x01400024, 0x0140003c, 0x01400040
INTERRUPT = 0x01050000
DISK = 0x03020000
NEW_THREAD, NEW_THREAD_NAME, EXEC_NAME = 0x07000004, 0x07010004, 0x07010008
VECTORS = {0xdd: "timer", 0xde: "another processor", 0xdf: "another processor"}


class Start:
    def __init__(self, log):
        text = open(log + ".txt").read().split("\n")
        self.t0 = float(text[0])
        self.marks = [(int(m[1]) / 1e3, m[2]) for m in (re.search(r"mark +(\d+) us .*\) (.*)", line) for line in text) if m]
        host = [line.split() for line in text if re.match(r"(python|end) [\d.]+$", line)]
        self.host = [(float(t) - self.t0, what) for what, t in host]
        with gzip.open(log + ".prof.json.gz", "rt") as f:
            prof = json.load(f)
        self.shift = prof["epoch"] / 1e9 - self.t0
        self.hz, self.interval, self.names = prof["tsc_hz"], prof["interval"], {int(a, 16): n for a, n in prof["names"].items()}
        self.stacks = [tuple(s) for s in prof["stacks"]]
        self.samples = collections.defaultdict(list)
        off = sorted(s[3] - s[0] * self.hz // 10**9 for s in prof["samples"])
        self.tsc_off = off[len(off) // 2]
        for at, a, b, tsc, cpu, kind, reason, stack in prof["samples"]:
            self.samples[cpu].append((a / 1e9 + self.shift, b / 1e9 + self.shift, kind, reason, self.stacks[stack]))
        for s in self.samples.values():
            s.sort(key=lambda x: x[0])
        self.starts = {c: [s[0] for s in v] for c, v in self.samples.items()}
        self.slices = collections.defaultdict(list)
        for a, b, cpu, entries in prof["slices"]:
            self.slices[cpu].append((a / 1e9 + self.shift, b / 1e9 + self.shift, entries))
        self.trace = ktpack.load(log + ".kt.xz") if os.path.exists(log + ".kt.xz") else None
        if self.trace:
            self.read_trace()

    def kernel_time(self, ns):
        tsc = self.trace["tsc"] + (ns - self.trace["now"]) * self.hz // 10**9
        return (tsc - self.tsc_off) / self.hz + self.shift

    def read_trace(self):
        """running: thread: [(from, to, cpu)], woken: thread: [(time, waker or None, vector, cpu)], blocked: thread: [(time, why)]"""
        self.running, self.woken, self.blocked = (collections.defaultdict(list) for _ in range(3))
        self.idle, self.events = set(), []
        self.asked, self.answered = {}, collections.defaultdict(list)
        on, inside, waits, new, names = {}, collections.defaultdict(list), {}, {}, {}
        for ns, thread, cpu, debugid, a1, a2, a3, a4 in sorted(self.trace["events"]):
            t, code, func = self.kernel_time(ns), debugid & ~3, debugid & 3
            self.events.append((t, thread, cpu, debugid, a1, a2, a3, a4))
            if code in (SCHED, HANDOFF):
                old = on.get(cpu)
                if old:
                    self.running[old[0]].append((old[1], t, cpu))
                elif thread:
                    self.running[thread].append((None, t, cpu))
                on[cpu] = (a2, t)
            elif code & 0xffff0000 == DISK:
                if code >> 2 & 1:
                    self.answered[thread].append((t, self.asked.get(a1)))
                else:
                    self.asked[a1] = (t, thread, "%s %d KB at %d" % ("read" if code >> 2 & 2 else "write", a4 >> 10, a3))
            elif code == NEW_THREAD:
                new[thread] = a1
            elif code in (NEW_THREAD_NAME, EXEC_NAME):
                name = struct.pack("<4Q", a1, a2, a3, a4).split(b"\0")[0].decode(errors="replace")
                names[new.pop(thread, thread) if code == NEW_THREAD_NAME else thread] = name
            elif code == IDLE and func == 1:
                self.idle.add(thread)
            elif code & 0xffff0000 == INTERRUPT:
                if func == 1:
                    inside[cpu].append(a1 & 0xff)
                elif func == 2 and inside[cpu]:
                    inside[cpu].pop()
            elif code == RUNNABLE:
                self.woken[a1].append((t, None if inside[cpu] else thread, inside[cpu][-1] if inside[cpu] else None, cpu))
            elif code == WAIT:
                waits[thread] = a1
            elif code == BLOCK:
                self.blocked[thread].append((t, a1, self.names.get(a2, ""), self.names.get(waits.pop(thread, 0), "")))
        self.trace["names"] = {**names, **{t: n for t, n in self.trace["names"].items() if n and n != "kernel_task"}}
        end = self.events[-1][0]
        for cpu, (thread, t) in on.items():
            self.running[thread].append((t, end, cpu))
        self.first = self.events[0][0]
        self.ends = {thread: [r[1] for r in runs] for thread, runs in self.running.items()}

    def name(self, thread):
        return self.trace["names"].get(thread) or "thread %x" % thread

    def path(self, end, thread):
        """Backwards from END in THREAD: [(from, to, kind, who, cpu or None, detail)], in the order of time."""
        out, t, waiting, left = [], end, [], end
        while t > self.first:
            runs = self.running.get(thread, [])
            i = bisect.bisect_left(self.ends.get(thread, []), t)
            run = runs[i] if i < len(runs) and (runs[i][0] is None or runs[i][0] < t) else None
            if run:
                start = max(run[0] if run[0] is not None else self.first, self.first)
                out.append((start, t, "run", thread, run[2], ""))
                t = start
                continue
            before = runs[i - 1][1] if i else self.first
            wakes = [w for w in self.woken.get(thread, []) if before - 2e-6 <= w[0] <= t]
            if not wakes:
                if t - before > 0:
                    out.append((before, t, "cpu", thread, None, "preempted, or its waking wasn't recorded"))
                t = before
                if not i:
                    break
                continue
            at, waker, vector, cpu = wakes[0]
            if at < t:
                out.append((at, t, "cpu", thread, None, ""))
            t = at
            why = [b for b in self.blocked.get(thread, []) if b[0] <= at]
            waiting.append((thread, before))
            if waker is not None and waker != thread and waker not in self.idle:
                thread, left = waker, t
                continue
            io = [a for when, a in self.answered.get(thread, []) if t <= when <= left and a and self.first < a[0] < t]
            if io:
                asked, thread, what = io[-1]
                out.append((asked, t, "disk", thread, None, what))
                t, left = asked, asked
                waiting = [w for w in waiting if w[1] < t]
                continue
            waiting = [w for w in waiting if w[1] < t] or [(thread, before)]
            thread, before = max(waiting, key=lambda w: w[1])
            waiting.remove((thread, before))
            left = before
            why = [b for b in self.blocked.get(thread, []) if b[0] <= t]
            what = VECTORS.get(vector, "vector %#x" % vector if vector is not None else "idle processor")
            detail = "%s; %s" % (what, "; ".join(x for x in why[-1][2:] if x) if why else "")
            out.append((before, t, "timer" if what == "timer" else "device", thread, None, detail))
            t = before
        return out[::-1]

    def sampled(self, cpu, a, b):
        """The samples of CPU between A and B, cut to it."""
        i = max(0, bisect.bisect_right(self.starts.get(cpu, []), a) - 1)
        for s in self.samples.get(cpu, [])[i:]:
            if s[0] >= b:
                break
            lo, hi = max(a, s[0]), min(b, s[1])
            if hi > lo:
                yield lo, hi, s[2], s[3], s[4]

    def exits(self, cpu, a, b):
        """Exits on CPU between A and B, by share of the slices: {name: [count, seconds in the VMM]}"""
        out = collections.defaultdict(lambda: [0.0, 0.0])
        for lo, hi, entries in self.slices.get(cpu, []):
            share = (min(b, hi) - max(a, lo)) / (hi - lo) if hi > lo else 0
            if share > 0:
                for name, kind, n, ns in entries:
                    if kind in (1, 2, 3, 4, 5, 6, 7, 10):
                        out[name][0] += n * share
                        out[name][1] += ns * share / 1e9
        return out


def pieces(start, path):
    """The path with its running parts cut along the samples: (from, to, kind, who, detail or None, stack from the outside in)."""
    for a, b, kind, thread, cpu, detail in path:
        who = start.name(thread) if start.trace and thread is not None else "first processor"
        if kind != "run":
            yield a, b, kind, who, detail, ()
            continue
        at = a
        for lo, hi, what, reason, stack in start.sampled(cpu, a, b):
            if lo - at > 1e-9:
                yield at, lo, "run", who, "no sample", ()
            yield lo, hi, ("run", "vmm", "halted")[what], who, "", tuple(reversed(stack))
            at = hi
        if b - at > 1e-9:
            yield at, b, "run", who, "no sample", ()


def tree(rows, least):
    total, children = collections.Counter(), collections.defaultdict(set)
    for keys, ms in rows:
        for i in range(len(keys)):
            total[keys[:i + 1]] += ms
            children[keys[:i]].add(keys[:i + 1])

    def show(key, depth):
        for child in sorted(children[key], key=lambda c: -total[c]):
            if total[child] >= least:
                print("%8.1f  %s%s" % (total[child], "  " * depth, child[-1]))
                show(child, depth + 1)
    show((), 0)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("log")
    ap.add_argument("--tree", type=float, metavar="MS", help="the path as a tree of threads and functions, down to MS")
    ap.add_argument("--path", type=float, metavar="MS", help="the path in the order of time, pieces under MS joined to their neighbours")
    ap.add_argument("--end", metavar="THREAD@T", help="where the path ends: a thread (hex) and seconds since the command")
    ap.add_argument("--from", dest="start", type=float, default=0)
    ap.add_argument("--to", dest="stop", type=float, default=1e9)
    a = ap.parse_args()
    s = Start(a.log)
    print("the command at 0; the VMM's process at %.3f; its marks: %s" % (s.shift, ", ".join("%s %.0f ms" % (n, t) for t, n in s.marks)))
    print("the host: %s" % ", ".join("%s %.3f" % (what, t) for t, what in s.host))
    if s.trace:
        print("the kernel records from %.3f to %.3f, %d events" % (s.first, s.events[-1][0], len(s.events)))
    if a.end and s.trace:
        thread, t = a.end.split("@")
        path = s.path(float(t), int(thread, 16))
        path.insert(0, (s.shift, min(path[0][0], s.first), "run", None, 0, ""))
    else:
        path = [(s.shift, a.stop if a.stop < 1e9 else max(v[-1][1] for v in s.samples.values()), "run", None, 0, "")]
    path = [(max(x[0], a.start), min(x[1], a.stop)) + x[2:] for x in path if x[1] > a.start and x[0] < a.stop]
    rows = list(pieces(s, path))
    kinds = collections.Counter()
    for lo, hi, kind, *_ in rows:
        kinds[kind] += (hi - lo) * 1e3
    print("in all %.1f ms: %s" % (sum(kinds.values()), ", ".join("%s %.1f" % k for k in kinds.most_common())))
    exits = collections.defaultdict(lambda: [0.0, 0.0])
    for lo, hi, kind, thread, cpu, _ in path:
        if cpu is not None:
            for name, (n, sec) in s.exits(cpu, lo, hi).items():
                exits[name][0] += n
                exits[name][1] += sec
    print("exits on the path: " + ", ".join("%s %.0f (%.0f ms)" % (n, c, t * 1e3) for n, (c, t) in sorted(exits.items(), key=lambda x: -x[1][0])[:14]))
    if a.tree is not None:
        print("\n   ms along the path")
        tree([((kind, who) + ((detail,) if detail else ()) + stack, (hi - lo) * 1e3) for lo, hi, kind, who, detail, stack in rows], a.tree)
    if a.path is not None:
        print("\n    from       to      ms  kind    who")
        group = []

        def flush():
            if group:
                ms = collections.Counter()
                for lo, hi, kind, who, detail, stack in group:
                    ms[kind, who, detail, stack[-6:]] += (hi - lo) * 1e3
                (kind, who, detail, stack), most = ms.most_common(1)[0]
                print("%8.4f %8.4f %7.1f  %-7s %s: %s%s" % (group[0][0], group[-1][1], (group[-1][1] - group[0][0]) * 1e3, kind, who, detail, " > ".join(stack)))
                group.clear()
        for r in rows:
            if group and ((r[2], r[3]) != (group[-1][2], group[-1][3]) or r[5][:-2] != group[-1][5][:-2]) and \
                    ((group[-1][1] - group[0][0]) * 1e3 >= a.path or (r[1] - r[0]) * 1e3 >= a.path):
                flush()
            group.append(r)
        flush()


if __name__ == "__main__":
    try:
        main()
    except BrokenPipeError:
        sys.stderr.close()
