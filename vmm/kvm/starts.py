#!/usr/bin/env python3
"""Start firmware or our own XNU in uvm-vmm many times: does each start print, and does it get to its end?

    starts.py [-n STARTS] [-j AT_ONCE] [-t SECONDS] [-c CPUS] [-m MB] [-u TEXT] [-e STATUS] [-v] [-o FOLDER] FILE [-- uvm-vmm options]

FILE is a firmware (.fd) or a kernel collection of our own XNU (.kc, vmm/kernel/linux/boot/mkcollection.py), which
starts without firmware; -r gives it a disk in memory with process 1, -a its boot arguments. A start is good when the
regular expression TEXT comes out of the serial port (default: the shell, the message for a machine without disks, or
the last line of our process 1), or with -e when the VMM ends with STATUS (2: the guest asked for a restart, which our
process 1 does last, so it works with -a serial=0 too). The output of bad starts, with the VMM's own at the end, is kept in FOLDER; -v prints
it for every start. UVM_VMM names the VMM's program. XNU sees an Intel processor on any host.
Apple's kernels don't belong here: they stay on Macs.
"""
import argparse
import concurrent.futures
import os
import pathlib
import re
import select
import signal
import statistics
import subprocess
import sys
import tempfile
import time
import uuid

HERE = pathlib.Path(__file__).resolve().parent
VMM = os.environ.get("UVM_VMM", str(HERE.parent / "hv/build/uvm-vmm-core"))
PANIC = b"Please go to https://panic.apple.com"


def start(number, o, more):
    keep = pathlib.Path(o.folder) / f"{pathlib.Path(o.firmware).stem}-{number}.txt"
    boot = f"bootrom,{o.firmware}"
    if o.firmware.endswith(".kc"):
        boot = f"kcboot,{o.firmware},{uuid.uuid4()},{o.arguments}{' rd=md0' if o.ramdisk else ''}"
    command = [VMM, "-A", "-H", "-P", "-u", "-w", "-c", str(o.cpus), "-m", f"{o.megabytes}M", "-s", "0:0,hostbridge",
               *more, "-s", "31,lpc", "-l", "com1,stdio", "-f", boot]
    environment = dict(os.environ)
    if o.firmware.endswith(".kc"):
        environment["UVM_KVM_INTEL"] = "1"
    if o.ramdisk:
        environment["UVM_VMM_RAMDISK"] = o.ramdisk
    out, first, done = b"", None, None
    began = time.monotonic()
    with tempfile.TemporaryFile() as errors:
        p = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=errors, env=environment)
        while done is None and (left := began + o.seconds - time.monotonic()) > 0:
            if not select.select([p.stdout], [], [], left)[0]:
                break
            data = os.read(p.stdout.fileno(), 65536)
            if not data:
                break
            now = time.monotonic() - began
            if first is None:
                first = now
            out += data
            if o.ends is None and re.search(o.until.encode(), out):
                done = now
            elif PANIC in out:
                break
        if o.ends is not None and done is None:
            try:
                if p.wait(max(began + o.seconds - time.monotonic(), 0.1)) == o.ends:
                    done = time.monotonic() - began
            except subprocess.TimeoutExpired:
                pass
        if p.poll() is None:
            p.send_signal(signal.SIGQUIT)
            try:
                p.wait(5)
            except subprocess.TimeoutExpired:
                p.kill()
        status = p.wait()
        errors.seek(0)
        whole = out + b"\n== the VMM, status %d\n" % status + errors.read()
        if done is None:
            keep.write_bytes(whole)
        if o.verbose:
            print(whole.replace(b"\r", b"").decode(errors="replace"), flush=True)
    return number, first, done, len(out), status


def main():
    own, more = sys.argv[1:], []
    if "--" in own:
        own, more = own[: own.index("--")], own[own.index("--") + 1 :]
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("firmware")
    p.add_argument("-n", dest="starts", type=int, default=1)
    p.add_argument("-j", dest="jobs", type=int, default=1)
    p.add_argument("-t", dest="seconds", type=float, default=30)
    p.add_argument("-c", dest="cpus", type=int, default=1)
    p.add_argument("-m", dest="megabytes", type=int, default=1024)
    p.add_argument("-u", dest="until", default="Interactive Shell|No bootable option|press a key|UVM-INIT done")
    p.add_argument("-r", dest="ramdisk")
    p.add_argument("-a", dest="arguments", default="serial=3 debug=0x8")
    p.add_argument("-e", dest="ends", type=int)
    p.add_argument("-v", dest="verbose", action="store_true")
    p.add_argument("-o", dest="folder", default=".")
    o = p.parse_args(own)
    pathlib.Path(o.folder).mkdir(parents=True, exist_ok=True)
    good, firsts, silent = [], [], 0
    with concurrent.futures.ThreadPoolExecutor(o.jobs) as pool:
        for number, first, done, size, status in pool.map(lambda n: start(n, o, more), range(1, o.starts + 1)):
            if first is not None:
                firsts.append(first)
            if done is not None:
                good.append(done)
                continue
            silent += first is None
            print(f"start {number} failed: {size} bytes of output, VMM status {status}")
    name = pathlib.Path(o.firmware).name
    print(f"{name}, {o.cpus} CPUs: {len(good)} of {o.starts} starts good, {silent} without any output")
    for what, times in (("first output", firsts), ("end", good)):
        if times:
            print(f"  {what} after ms: fastest {min(times) * 1000:.0f}, median {statistics.median(times) * 1000:.0f}, slowest {max(times) * 1000:.0f}")
    return len(good) != o.starts


if __name__ == "__main__":
    sys.exit(main())
