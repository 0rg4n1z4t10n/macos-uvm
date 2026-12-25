#!/usr/bin/env python3
"""Time kernels against each other in QEMU, or show where one kernel spends its time.

    bench.py compare --init FILE [--rounds N] [--args BOOT_ARGS] NAME=WORKDIR NAME=WORKDIR ...
    bench.py profile --init FILE [--rounds N] [--args BOOT_ARGS] WORKDIR
    bench.py leave --init FILE [--rounds N] [--args BOOT_ARGS] WORKDIR      (KVM and root: every exit, with its cost)

WORKDIR holds build.sh's kernel. SMP, MEM, CPU and ACCEL are qemu.sh's. With VMM=uvm-vmm-core compare starts them in our
own VMM instead of QEMU; that one says by itself whether its memory is fresh, so --fresh-memory has no place there. NAME=WORKDIR,ARG,ARG adds boot arguments for
that name, mkboot.py's options where ARG starts with --, or variables for our VMM where it starts with UVM_.
COLLECTION="PAGES LIST" goes to mkcollection.py; RAW=1 takes the kernel file as it is (10.15 and older). Compare differences between names, from one run: the times themselves say nothing about a Mac.
"""
import argparse
import collections
import json
import mmap
import os
import pathlib
import re
import shutil
import socket
import statistics
import struct
import subprocess
import tempfile
import time
import uuid

HERE = pathlib.Path(__file__).resolve().parent
KVM = pathlib.Path("/sys/kernel/debug/kvm")
VMM = os.environ.get("VMM")
RAW = os.environ.get("RAW") == "1"
COLLECTION = os.environ.get("COLLECTION", "").split()
MARKS = [("entry", "UVM-STUB|mark .* (kernel or firmware|hand-over)$"), ("first line", "Darwin Kernel Version"), ("page structs", "pmap_startup\\(\\) init/release"),
         ("VM up", "vm_compressor_mode"), ("IPC tables", "mig_table_max"), ("drivers", "UVMPlatformExpert:"),
         ("BSD starts", "Copyright \\(c\\) 1982"), ("network", "dlil_init: Waiting"), ("root", "BSD root:"),
         ("process 1 loads", "load_init_program:"), ("process 1 runs", "UVM-INIT hello from process"),
         ("its child ends", "UVM-INIT child ended")]


def build(work, out, args, init, options=()):
    if RAW:
        shutil.copy(work / "kernel", out / "kc")
    else:
        subprocess.run([HERE / "mkcollection.py", work / "kernel", out / "kc", *COLLECTION], check=True, stdout=subprocess.DEVNULL)
    subprocess.run([HERE / "mkboot.py", out / "kc", out / "elf", "--args", args, "--ramdisk", init, *(e for e in options if e[:2] == "--")], check=True, stdout=subprocess.DEVNULL)
    if VMM:
        pathlib.Path(out, "kc.json").write_text(json.dumps([args, str(pathlib.Path(init).resolve()), dict(e.split("=", 1) for e in options if e[:2] != "--")]))
        return out / "kc"
    return out / "elf"


def exits():
    try:
        return {f.name: int(f.read_text()) for f in KVM.iterdir() if f.is_file() and f.name.endswith("exits")}
    except (OSError, ValueError):
        return {}


class Lost(Exception):
    pass


def boot(elf, options=(), started=None, ram=None, limit=60):
    """One start: the host time, KVM's exit counts and the guest memory in use at each mark."""
    if ram:
        options = [*options, "-object", f"memory-backend-file,id=m,size={os.environ.get('MEM', 2048)}M,mem-path={ram},share=on",
                   "-machine", "memory-backend=m"]
    seen, log = {}, []
    before = exits()
    command, environment = [HERE / "qemu.sh", elf, "-serial", "stdio", *options], dict(os.environ)
    if VMM:
        args, init, extra = json.loads(elf.with_name("kc.json").read_text())
        command = [VMM, "-A", "-H", "-P", "-u", "-w", "-c", os.environ.get("SMP", "1"), "-m", os.environ.get("MEM", "2048") + "M",
                   "-s", "0:0,hostbridge", "-s", "31,lpc", "-l", "com1,stdio", "-f", f"kcboot,{elf},{uuid.uuid4()},{args}"]
        environment |= {"UVM_KVM_INTEL": "1", "UVM_VMM_MARKS": "1", "UVM_VMM_RAMDISK": init, **extra}
    qemu = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=environment)
    end = time.monotonic() + limit
    os.set_blocking(qemu.stdout.fileno(), False)
    text, sampler = b"", None
    try:
        while time.monotonic() < end and MARKS[-1][0] not in seen:
            data = os.read(qemu.stdout.fileno(), 65536) if _ready(qemu.stdout, 0.0005 if sampler else 0.05) else None
            if data == b"":
                break
            now = time.monotonic()
            if data:
                text += data
                *lines, text = text.split(b"\n")
                for line in lines:
                    line = line.decode(errors="replace").strip()
                    log.append(line)
                    for name, pattern in MARKS:
                        if name not in seen and re.search(pattern, line):
                            seen[name] = now, {k: v - before.get(k, 0) for k, v in exits().items()}, ram.stat().st_blocks // 2048 if ram else 0
            if started and "entry" in seen:
                sampler = sampler or started(seen)
                next(sampler)
    except (OSError, ValueError, TypeError, AttributeError) as e:
        raise Lost(f"{type(e).__name__} while sampling after {list(seen)[-1]!r}; the last lines: " + " | ".join(log[-6:]))
    finally:
        qemu.kill()
        qemu.wait()
    if MARKS[-1][0] not in seen and RAW and any("UVM-INIT done" in line for line in log):
        return boot(elf, options, started, ram, limit)    # old kernels let the lines of two processors mix
    if MARKS[-1][0] not in seen:
        raise SystemExit("no process 1; the last lines:\n" + "\n".join(log[-15:]))
    return seen


def _ready(stream, seconds):
    import select
    return bool(select.select([stream], [], [], seconds)[0])


def compare(a):
    names = {}
    with tempfile.TemporaryDirectory() as t:
        for item in a.kernels:
            name, _, rest = item.partition("=")
            work, *extra = rest.split(",")
            out = pathlib.Path(t, name)
            out.mkdir()
            options = [e for e in extra if e[:2] == "--" or e[:4] == "UVM_"]
            names[name] = build(pathlib.Path(work), out, " ".join([a.args, *(e for e in extra if e not in options)]), a.init, options), []
        order = list(names)
        for elf, _ in names.values():
            boot(elf)
        for r in range(a.rounds):
            for i in range(len(order)):
                elf, runs = names[order[(i + r) % len(order)]]
                runs.append(boot(elf))
        touched = {}
        with tempfile.TemporaryDirectory(dir="/dev/shm") as shm:
            for n in order:
                ram = pathlib.Path(shm, "ram")
                touched[n] = boot(names[n][0], ram=None if VMM else ram)
                ram.unlink(missing_ok=True)
    first = order[0]

    def spans(runs):
        rows = {}
        for (m0, _), (m1, _) in [*zip(MARKS, MARKS[1:]), (MARKS[0], MARKS[-1])]:
            label = m1 if m0 != MARKS[0][0] or m1 == MARKS[1][0] else "all of it"
            rows[label] = [(r[m1][0] - r[m0][0]) * 1000 for r in runs if m0 in r and m1 in r]
        return rows

    rows = {n: spans(runs) for n, (_, runs) in names.items()}
    print(f"ms up to each mark from the one before: median (lowest to highest) of {a.rounds} rounds, rotating order")
    print(f"{'':16}" + "".join(f"{n:>26}" for n in order))
    for label in rows[first]:
        cells = [f"{statistics.median(v):.1f} ({min(v):.1f} to {max(v):.1f})" if (v := rows[n][label]) else "-" for n in order]
        print(f"{label:16}" + "".join(f"{c:>26}" for c in cells))
    if not VMM:
        print("guest memory touched since the start, MB, one start each")
    for m, _ in MARKS if not VMM else ():
        print(f"{m:16}" + "".join(f"{touched[n][m][2]:>26}" for n in order))
    last = MARKS[-1][0]
    for n in order[1:]:
        both = [y - x for x, y in zip(rows[first]["all of it"], rows[n]["all of it"])]
        print(f"{n} minus {first}, round by round: median {statistics.median(both):+.1f} ms, "
              f"{sum(d < 0 for d in both)} of {len(both)} rounds faster")
    if names[first][1][0][last][1]:
        print("KVM exits from entry to process 1, median")
        for k in sorted(names[first][1][0][last][1]):
            v = [statistics.median(r[last][1][k] - r["entry"][1][k] for r in names[n][1]) for n in order]
            if any(v):
                print(f"{k:24}" + "".join(f"{x:>14.0f}" for x in v))


class Sampler:
    """Stops the guest every so often and reads each processor's stack from its memory."""

    def __init__(self, sock, ram, below):
        self.path, self.ram, self.below, self.samples = sock, ram, below, []

    def command(self, name, **arguments):
        self.io.write(json.dumps({"execute": name, "arguments": arguments}).encode() + b"\n")
        self.io.flush()
        while True:
            answer = json.loads(self.io.readline())
            if "return" in answer or "error" in answer:
                return answer.get("return")

    def read(self, phys):
        if phys >= 1 << 32:
            phys -= (1 << 32) - self.below
        elif phys >= self.below:
            return 0
        return struct.unpack_from("<Q", self.mem, phys)[0] if phys + 8 <= len(self.mem) else 0

    def virt(self, cr3, va):
        table = cr3 & 0xFFFFFFFFFF000
        for shift in (39, 30, 21, 12):
            entry = self.read(table + (va >> shift & 511) * 8)
            if not entry & 1:
                return 0
            if shift == 12 or (entry & 0x80 and shift != 39):
                mask = (1 << shift) - 1
                return self.read((entry & 0xFFFFFFFFFF000 & ~mask) | (va & mask))
            table = entry & 0xFFFFFFFFFF000

    def __call__(self, seen):
        s = socket.socket(socket.AF_UNIX)
        s.settimeout(5)
        s.connect(str(self.path))
        self.io = s.makefile("rwb")
        self.io.readline()
        self.command("qmp_capabilities")
        with open(self.ram, "rb") as f:
            self.mem = mmap.mmap(f.fileno(), 0, prot=mmap.PROT_READ)
        while True:
            self.command("stop")
            text = self.command("human-monitor-command", **{"command-line": "info registers -a"})
            cpus = []
            for cpu in text.split("CPU#")[1:]:
                r = {k: int(v, 16) for k, v in re.findall(r"\b(RIP|RBP|RSP|CR3)=([0-9a-f]+)", cpu)}
                if "RIP" not in r:
                    continue
                stack, frame = [r["RIP"]], r["RBP"]
                while len(stack) < 40 and frame >> 47 == 0x1FFFF and not frame & 7:
                    back = self.virt(r["CR3"], frame + 8)
                    if back >> 47 != 0x1FFFF:
                        break
                    stack.append(back - 1)
                    up = self.virt(r["CR3"], frame)
                    if up <= frame:
                        break
                    frame = up
                cpus.append(("HLT=1" in cpu, stack))
            self.samples.append((len(seen), cpus))
            self.command("cont")
            yield


def profile(a):
    work, mem = pathlib.Path(a.kernels[0]), int(os.environ.get("MEM", 2048))
    below = (2048 if mem >= 2816 else mem) << 20
    every, plain, sampled = [], [], []
    with tempfile.TemporaryDirectory() as t, tempfile.TemporaryDirectory(dir="/dev/shm") as shm:
        t = pathlib.Path(t)
        elf = build(work, t, a.args, a.init)
        boot(elf)
        lost = 0
        while len(plain) < a.rounds:
            r = boot(elf)
            plain.append((r[MARKS[-1][0]][0] - r["entry"][0]) * 1000)
            ram = pathlib.Path(shm, "ram")
            s = Sampler(t / "qmp", ram, below)
            try:
                r = boot(elf, ["-qmp", f"unix:{t}/qmp,server=on,wait=off"], s, ram)
            except Lost as e:
                print(f"left out: {e}")
                ram.unlink()
                plain.pop()
                lost += 1
                if lost > a.rounds:
                    raise SystemExit("too many starts lost")
                continue
            sampled.append((r[MARKS[-1][0]][0] - r["entry"][0]) * 1000)
            every += s.samples
            ram.unlink()
    total = statistics.median(plain)
    print(f"{total:.0f} ms from entry to process 1 without sampling, {statistics.median(sampled):.0f} ms with; {len(every)} samples in {a.rounds} starts")
    addresses = sorted({x for _, cpus in every for _, st in cpus for x in st if x >> 47})
    names = symbols(work, addresses)
    ms = total / len(every)
    own, within, idle, waits = collections.Counter(), collections.Counter(), 0, 0
    stages = collections.defaultdict(lambda: [0, 0, collections.Counter()])
    for stage, cpus in every:
        stages[stage][0] += 1
        busy = 0
        for halted, stack in cpus:
            chain = [names.get(x, "?") for x in stack]
            if halted or any(n in ("machine_idle", "acpi_idle", "processor_idle") for n in chain[:4]):
                idle += 1
                continue
            busy += 1
            own[chain[0]] += 1
            within.update(set(chain))
            stages[stage][2].update(set(chain))
        waits += not busy
        stages[stage][1] += not busy
    print(f"all processors together: {sum(own.values()) * ms:.0f} ms busy, {idle * ms:.0f} ms idle; all idle at once: {waits * ms:.0f} ms")
    for title, counter in (("in the function itself", own), ("in the function and what it calls", within)):
        print(f"\nms {title}")
        for n, c in counter.most_common(a.top):
            print(f"{c * ms:8.1f}  {n}")
    chains = collections.Counter()
    for _, cpus in every:
        for halted, stack in cpus:
            chain = [names.get(x, "?") for x in stack]
            if not halted and chain[0] in ("bzero", "memset", "memcpy", "memmove", "bcopy"):
                chains[" < ".join(chain[:7])] += 1
    print("\nms, who clears and copies")
    for n, c in chains.most_common(a.top):
        print(f"{c * ms:8.1f}  {n}")
    print("\nstage by stage: ms, and the functions with what they call")
    for stage, (n, still, counter) in sorted(stages.items()):
        print(f"{n * ms:8.1f}  up to {MARKS[min(stage, len(MARKS) - 1)][0]!r}, all idle {still * ms:.1f}")
        for f, c in counter.most_common(a.stage_top):
            print(f"{c * ms:16.1f}  {f}")


TRACE = pathlib.Path("/sys/kernel/tracing/instances/uvm")


def leave(a):
    """Every time the guest leaves the processor: why, where from, and how long the host takes."""
    work = pathlib.Path(a.kernels[0])
    TRACE.mkdir(exist_ok=True)
    (TRACE / "buffer_size_kb").write_text("65536")
    (TRACE / "trace_clock").write_text("mono")
    for e in ("kvm_exit", "kvm_entry"):
        (TRACE / f"events/kvm/{e}/enable").write_text("1")
    spent, count, stages, plain = collections.Counter(), collections.Counter(), collections.Counter(), []
    with tempfile.TemporaryDirectory() as t:
        elf = build(work, pathlib.Path(t), a.args, a.init)
        boot(elf)
        for _ in range(a.rounds):
            r = boot(elf)
            plain.append((r[MARKS[-1][0]][0] - r["entry"][0]) * 1000)
        lost, traced = 0, []
        for _ in range(a.rounds):
            (TRACE / "trace").write_text("")
            (TRACE / "tracing_on").write_text("1")
            r = boot(elf)
            (TRACE / "tracing_on").write_text("0")
            marks = [(r[m][0], m) for m, _ in MARKS]
            traced.append((marks[-1][0] - marks[0][0]) * 1000)
            out = {}
            for line in open(TRACE / "trace", errors="replace"):
                m = re.search(r"\s(\d+\.\d+): (kvm_exit|kvm_entry): vcpu (\d+)(?:.*?reason (\S+) rip (0x[0-9a-f]+))?", line)
                if not m:
                    continue
                now, cpu = float(m[1]), m[3]
                if m[2] == "kvm_exit" and m[4]:
                    out[cpu] = now, m[4], int(m[5], 16)
                elif m[2] == "kvm_entry" and cpu in out:
                    then, why, rip = out.pop(cpu)
                    if marks[0][0] <= then <= marks[-1][0]:
                        stage = next(n for at, n in marks[1:] if then <= at)
                        spent[why, rip, stage] += (now - then) * 1000 / a.rounds
                        count[why, rip, stage] += 1 / a.rounds
    (TRACE / "tracing_on").write_text("0")
    names = symbols(work, sorted({rip for _, rip, _ in spent if rip >> 47}))
    halts = ("HLT", "hlt")
    print(f"{statistics.median(plain):.1f} ms from entry to the end without tracing, {statistics.median(traced):.1f} ms with; "
          "ms and exits per start, all processors together, mean")

    def table(title, key, keep=lambda k: True):
        ms, n = collections.Counter(), collections.Counter()
        for k, v in spent.items():
            if keep(k):
                ms[key(k)] += v
                n[key(k)] += count[k]
        print(f"\n{title}")
        for k, v in ms.most_common(a.top):
            print(f"{v:9.2f} ms {n[k]:8.0f} exits  {v * 1000 / n[k]:7.1f} us each  {k}")

    table("why", lambda k: k[0])
    table("why and in which function", lambda k: f"{k[0]:16} {names.get(k[1], 'user space')}", lambda k: k[0] not in halts)
    for _, stage in marks[1:]:
        table(f"up to {stage!r}", lambda k: f"{k[0]:16} {names.get(k[1], 'user space')}", lambda k: k[2] == stage and k[0] not in halts)


def symbols(work, addresses):
    out = subprocess.run([os.environ.get("SYMBOLIZER", "llvm-symbolizer-18"), "--no-inlines", "--output-style=JSON",
                          f"--obj={work}/kernel.dSYM/Contents/Resources/DWARF/kernel"],
                         input="\n".join(hex(x) for x in addresses) + "\n", text=True, capture_output=True, check=True).stdout
    names = {}
    for line in out.splitlines():
        d = json.loads(line)
        names[int(d["Address"], 16)] = (d.get("Symbol") or [{}])[0].get("FunctionName") or "?"
    return names


p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
p.add_argument("what", choices=["compare", "profile", "leave"])
p.add_argument("kernels", nargs="+")
p.add_argument("--init", required=True)
p.add_argument("--rounds", type=int, default=10)
p.add_argument("--args", default="serial=3 rd=md0")
p.add_argument("--top", type=int, default=45)
p.add_argument("--stage-top", type=int, default=25)
a = p.parse_args()
{"compare": compare, "profile": profile, "leave": leave}[a.what](a)
