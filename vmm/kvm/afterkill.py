#!/usr/bin/env python3
"""Start our own XNU at the moment another busy VM was killed: how often does it not get to its end, and how long is it
open to the fault of the commpage's first write (docs/boot-decisions.md, 48)?

    afterkill.py [-n STARTS] [-c CPUS] [-o FOLDER] KERNEL.kc PROCESS-1

Takes turns: after a kill and on a calm machine, with the VMM's change to the kernel and without it.
"""
import argparse
import collections
import os
import pathlib
import re
import statistics
import subprocess
import sys
import time

HERE = pathlib.Path(__file__).resolve().parent


def busy():
    """The VMMs that run."""
    found = set()
    for entry in pathlib.Path("/proc").glob("[0-9]*/cmdline"):
        try:
            if b"uvm-vmm-core" in entry.read_bytes().split(b"\0")[0]:
                found.add(entry.parent.name)
        except OSError:
            pass
    return found


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("kernel")
    p.add_argument("init")
    p.add_argument("-n", dest="starts", type=int, default=40)
    p.add_argument("-c", dest="cpus", type=int, default=4)
    p.add_argument("-o", dest="folder", type=pathlib.Path, default=pathlib.Path("afterkill"))
    o = p.parse_args()
    o.folder.mkdir(parents=True, exist_ok=True)
    load = [str(HERE / "load.py"), "-c", str(o.cpus), "-m", "4096", "-o", str(o.folder / "load"), "stop", "kill"]
    took, bad, count = collections.defaultdict(list), collections.Counter(), collections.Counter()
    for turn in range(o.starts * 4):
        killed, changed = turn % 2 == 0, turn % 4 < 2
        name = f"{'after a kill' if killed else 'calm'}, {'changed' if changed else 'as Apple wrote it'}"
        other = None
        if killed:
            other = subprocess.Popen(load, stdout=subprocess.DEVNULL, stderr=subprocess.STDOUT)
            while not (there := busy()) and other.poll() is None:
                time.sleep(0.05)
            while there and all(os.path.exists(f"/proc/{pid}") for pid in there):
                time.sleep(0.0005)
        environment = dict(os.environ, UVM_VMM_COMMPAGE="1" if changed else "0", UVM_VMM_COMMPAGE_TEST="0")
        r = subprocess.run([str(HERE / "starts.py"), "-v", "-c", str(o.cpus), "-m", "2048", "-t", "60", "-e", "2", "-r", o.init, "-o",
                            str(o.folder), o.kernel], env=environment, stdout=subprocess.PIPE, text=True, check=False)
        count[name] += 1
        if turn < 4:
            print(f"{name}: " + "; ".join(re.findall(r"kcboot: .*commpage.*", r.stdout)), flush=True)
        if r.returncode:
            bad[name] += 1
            (o.folder / f"bad-{turn}.txt").write_text(f"{name}\n{r.stdout}")
            print(f"turn {turn}, {name}: " + " ".join(re.findall(r"panic\(.*", r.stdout)[:1])[:200], flush=True)
        if found := re.search(r"first writes took ([\d.]+) and ([\d.]+) us", r.stdout):
            took[name] += [float(found[1]), float(found[2])]
        if other:
            other.wait()
    for name in sorted(count):
        times = sorted(took[name]) or [0]
        print(f"{name}: {bad[name]} of {count[name]} starts bad; {len(took[name])} first writes, us: median {statistics.median(times):.1f}, "
              f"90% {times[len(times) * 9 // 10]:.1f}, longest {times[-1]:.1f}, over 50: {sum(t > 50 for t in times)}")
    return any(bad[name] for name in bad if "changed" in name)


if __name__ == "__main__":
    sys.exit(main())
