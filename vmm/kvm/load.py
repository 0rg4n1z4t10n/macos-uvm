#!/usr/bin/env python3
"""Load on every device of a Linux guest at once, and what is on its disks when it is stopped in the middle of writes.

    load.py [-b uvm|qemu] [-n STARTS] [-j AT_ONCE] [-c CPUS] [-m MB] [-t SECONDS] [-T TAP] [-k 'KERNEL ARGUMENTS']
            [-w WORKERS] [-S SECTORS] [-o FOLDER] [-s NAME=VALUE]... load|starts|stop [HOW]...

load    nine disks, some hundred TCP and vsock connections in both directions, console and random numbers for some seconds
starts  a little of all that, meant for many starts (-n 200 -j 4)
stop    ends the VM while every disk is written to. HOW: kill (SIGKILL), quit (SIGQUIT, the VM is switched off),
        poweroff, reboot, crash (the guest's kernel does it, with the writers still running). All of them by default, in turn.

Afterwards each disk's image must hold every write that a flush followed, and nothing that was not written there.
-T names tap interfaces: TAP0 for the first VM at a time, TAP1 for the second and so on, made with sudo where they are missing;
without it there is no network card. -s sets a uvm.NAME of the guest (loadguest/load.c). The output of bad starts stays in
FOLDER. UVM_VMM and UVM_VMM_OPTIONS, UVM_QEMU_ACCEL and UVM_QEMU_OPTIONS as in testkernel.sh.
"""
import argparse
import concurrent.futures
import os
import pathlib
import queue
import random
import shutil
import signal
import subprocess
import sys
import tempfile
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent
VMM = os.environ.get("UVM_VMM", str(HERE.parent / "hv/build/uvm-vmm-core"))
MODULES = "virtio_pci virtio_blk virtio_net virtio_console sd_mod ahci virtio-rng vmw_vsock_virtio_transport".split()
VIRTIO_SLOTS, AHCI_SLOTS = (2, 3, 9, 10, 11), (4, 12, 13, 14)
DISKS = len(VIRTIO_SLOTS) + len(AHCI_SLOTS)
STOPS = {"kill": -signal.SIGKILL, "quit": 0, "poweroff": 0, "reboot": 2, "crash": 2}
SETTINGS = {
    "load": {"seconds": 15, "many": 300, "bytes": 200000, "short": 1000, "console": 200000, "limit": 90},
    "starts": {"seconds": 0, "many": 10, "bytes": 20000, "short": 10, "console": 2000, "limit": 40},
    "stop": {},
}


def build(folder):
    root = pathlib.Path(subprocess.run([HERE / "fetch-kernel.sh"], check=True, stdout=subprocess.PIPE, text=True).stdout.strip())
    version = next((root / "lib/modules").iterdir()).name
    kernel, initrd, tree = root / f"boot/vmlinuz-{version}", folder / "initrd", folder / "tree"
    sources = [pathlib.Path(__file__), HERE / "loadguest/load.c", HERE / "linuxguest/tool.c", kernel]
    if initrd.exists() and all(initrd.stat().st_mtime > f.stat().st_mtime for f in sources):
        return kernel
    shutil.rmtree(folder, ignore_errors=True)
    for name in ("bin", "mod"):
        (tree / name).mkdir(parents=True)
    for source, target in (("loadguest/load.c", tree / "init"), ("linuxguest/tool.c", tree / "bin/tool")):
        subprocess.run([os.environ.get("CC", "cc"), "-O2", "-w", "-static", "-o", target, HERE / source], check=True)
    order = []
    for module in MODULES:
        lines = subprocess.run(["modprobe", "-d", root, "-S", version, "--show-depends", module], check=True,
                               stdout=subprocess.PIPE, text=True).stdout.splitlines()
        for path in (pathlib.Path(line.split()[1]) for line in lines if line.startswith("insmod ")):
            name = path.name.removesuffix(".zst")
            if name not in order:
                order.append(name)
                subprocess.run(["zstd", "-q", "-d", "-f", path, "-o", tree / "mod" / name], check=True)
    (tree / "mod/order").write_text("\n".join(order) + "\n")
    with open(folder / "new", "wb") as f:
        subprocess.run("find . | cpio -o -H newc --quiet | gzip -1", shell=True, check=True, cwd=tree, stdout=f)
    (folder / "new").rename(initrd)
    return kernel


def make_tap(name, number):
    if subprocess.run(["ip", "link", "show", name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
        return
    sudo = [] if os.getuid() == 0 else ["sudo"]
    user = subprocess.run(["id", "-un"], check=True, stdout=subprocess.PIPE, text=True).stdout.strip()
    subprocess.run([*sudo, "ip", "tuntap", "add", name, "mode", "tap", "user", user], check=True)
    subprocess.run([*sudo, "ip", "addr", "add", f"10.0.{80 + number}.1/24", "dev", name], check=True)
    subprocess.run([*sudo, "ip", "link", "set", name, "up"], check=True)


class Place:
    """What one VM at a time uses: disk images, sockets, a tap interface and the servers the guest talks to."""

    def __init__(self, number, o):
        self.number, self.o = number, o
        self.folder = o.folder / f"vm{number}"
        self.folder.mkdir(exist_ok=True)
        self.sockets = pathlib.Path(tempfile.mkdtemp(prefix="uvm-load.", dir="/tmp"))
        self.tap = f"{o.tap}{number}" if o.tap else None
        self.port = 21000 + os.getpid() % 350 * 32 + number * 2  # below those the system hands out
        self.servers = []
        if self.tap:
            make_tap(self.tap, number)
        if self.tap or o.backend == "qemu":
            self.servers.append(subprocess.Popen([o.tool, "serve", f"tcp:0.0.0.0:{self.port}"]))
        if o.backend == "uvm":
            self.servers.append(subprocess.Popen([o.tool, "serve", f"unix:{self.sockets}/00000002.00000402"]))

    def close(self):
        for p in self.servers:
            p.terminate()
        shutil.rmtree(self.sockets, ignore_errors=True)
        shutil.rmtree(self.folder, ignore_errors=True)

    def disk(self, i):
        return self.folder / f"disk{i}"

    def arguments(self, settings):
        o = self.o
        all_settings = dict(settings, disks=DISKS, workers=o.workers, sectors=o.sectors)
        if o.backend == "qemu":
            all_settings.update(tcp=f"tcp:10.0.2.2:{self.port}")
        else:
            all_settings.update(vsock="vsock:2:1026")
            if self.tap:
                net = f"10.0.{80 + self.number}"
                all_settings.update(tcp=f"tcp:{net}.1:{self.port}", address=f"{net}.2")
        all_settings.update(o.set)
        return "console=ttyS0,115200 quiet panic=-1 " + o.kernel_arguments + "".join(f" uvm.{k}={v}" for k, v in all_settings.items())

    def command(self, arguments):
        o = self.o
        if o.backend == "qemu":
            disks = []
            for i in range(DISKS):
                device = "virtio-blk-pci" if i < len(VIRTIO_SLOTS) else f"ide-hd,bus=ide.{i - len(VIRTIO_SLOTS)}"
                disks += ["-drive", f"file={self.disk(i)},format=raw,if=none,id=d{i}", "-device", f"{device},drive=d{i}"]
            return ["qemu-system-x86_64", "-accel", os.environ.get("UVM_QEMU_ACCEL", "tcg"), "-cpu", "max", "-machine", "q35,hpet=on",
                    "-smp", str(o.cpus), "-m", str(o.megabytes), "-nodefaults", "-no-user-config", "-display", "none", "-no-reboot",
                    "-chardev", "stdio,id=com1,signal=off", "-serial", "chardev:com1", *disks,
                    "-netdev", f"user,id=net,hostfwd=tcp:127.0.0.1:{self.port + 1}-:7000", "-device", "virtio-net-pci,netdev=net",
                    "-device", "virtio-rng-pci", "-chardev", f"socket,id=hvc,path={self.sockets}/hvc,server=on,wait=off",
                    "-device", "virtio-serial-pci", "-device", "virtconsole,chardev=hvc", *os.environ.get("UVM_QEMU_OPTIONS", "").split(),
                    "-kernel", str(o.kernel), "-initrd", str(o.build / "initrd"), "-append", arguments]
        slots = [("virtio-blk", s) for s in VIRTIO_SLOTS] + [("ahci-hd", s) for s in AHCI_SLOTS]
        devices = [f"{slot},{kind},{self.disk(i)}" for i, (kind, slot) in enumerate(slots)]
        devices += ["5,virtio-rnd", f"7,virtio-sock,guest_cid=3,path={self.sockets}", f"8,virtio-console,hvc={self.sockets}/hvc"]
        devices += [f"6,virtio-tap,{self.tap}"] if self.tap else []
        return [VMM, "-A", "-c", str(o.cpus), "-m", f"{o.megabytes}M", "-s", "0:0,hostbridge", "-s", "31,lpc", "-l", "com1,stdio",
                *(x for d in devices for x in ("-s", d)), *os.environ.get("UVM_VMM_OPTIONS", "").split(),
                "-f", f"kexec,{o.kernel},{o.build / 'initrd'},{arguments}"]

    def from_the_host(self, settings):
        """The connections that start on the host."""
        tool, many, size, short = self.o.tool, str(settings["many"]), str(settings["bytes"]), str(settings["short"])
        addresses = []
        if self.o.backend == "uvm":
            addresses.append(("vsock", f"unix:{self.sockets}/connect!00000003.00000401"))
            if self.tap:
                addresses.append(("tcp", f"tcp:10.0.{80 + self.number}.2:7000"))
        else:
            addresses.append(("tcp", f"tcp:127.0.0.1:{self.port + 1}"))
            many = "1"  # QEMU's own network resets some of several at once
        return [(f"{name}-{what}-from-host", [tool, what, address, *more]) for name, address in addresses
                for what, more in (("echo", (size, many)), ("calls", (short,)))]


class Said:
    """What a process prints, from its start."""

    def __init__(self, stream):
        self.data, self.over, self.news = b"\n", False, threading.Condition()
        self.thread = threading.Thread(target=self.read, args=(stream,), daemon=True)
        self.thread.start()

    def read(self, stream):
        while more := os.read(stream.fileno(), 65536):
            with self.news:
                self.data += more
                self.news.notify_all()
        with self.news:
            self.over = True
            self.news.notify_all()

    def wait_for(self, text, until):
        """Until a line starts with TEXT; False if the process ends before."""
        with self.news:
            return self.news.wait_for(lambda: b"\n" + text in self.data or self.over, max(until - time.monotonic(), 0)) and \
                b"\n" + text in self.data

    def text(self):
        self.thread.join(10)
        return self.data.decode(errors="replace").replace("\r", "")[1:]


def one_start(place, mode, how, seed):
    """Problems of one VM, and what it said."""
    o, problems, notes = place.o, [], []
    settings = dict(SETTINGS[mode], **{k: v for k, v in o.set.items() if k in SETTINGS[mode]})
    for i in range(DISKS):
        subprocess.run([o.judge, "image", place.disk(i), str(i), str(o.workers), str(o.sectors)], check=True)
    if mode == "stop":
        settings["mode"] = {"poweroff": "stop-poweroff", "reboot": "stop-reboot", "crash": "stop-crash"}.get(how, "stop")
        settings["after"] = random.Random(seed).randrange(0, 1500)
    else:
        settings["answer"] = 1
    helpers, status, began = [], None, time.monotonic()
    until = began + o.seconds
    with tempfile.TemporaryFile() as err:
        p = subprocess.Popen(place.command(place.arguments(settings)), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=err)
        said = Said(p.stdout)
        try:
            if mode == "stop":
                if not said.wait_for(b"writing", until):
                    problems.append("the guest never came to its writes")
                elif how in ("kill", "quit"):
                    time.sleep(settings["after"] / 1000)
                    p.send_signal(signal.SIGKILL if how == "kill" else signal.SIGTERM if o.backend == "qemu" else signal.SIGQUIT)
            else:
                reflect = None
                for _ in range(200):
                    if (place.sockets / "hvc").exists():
                        reflect = subprocess.Popen([o.tool, "reflect", f"unix:{place.sockets}/hvc"], stderr=subprocess.DEVNULL)
                        break
                    time.sleep(0.02)
                if said.wait_for(b"ready", until):
                    for name, command in place.from_the_host(settings):
                        helpers.append((name, subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)))
                for name, h in helpers:
                    try:
                        note = h.communicate(timeout=max(until - time.monotonic(), 1))[0].strip().replace("\n", "; ")
                    except subprocess.TimeoutExpired:
                        h.kill()
                        note = "not over in time"
                    notes.append(f"{'FAIL' if h.returncode else 'ok'} {name} {note[-500:]}")
                p.stdin.write(b"\n")
                p.stdin.flush()
                if reflect:
                    said.wait_for(b"DONE", until)
                    reflect.terminate()
                    reflect.wait()
            status = p.wait(max(until - time.monotonic(), 1))
        except subprocess.TimeoutExpired:
            problems.append(f"not over after {o.seconds} s")
        except BrokenPipeError:
            pass
        if p.poll() is None:
            p.send_signal(signal.SIGQUIT)
            try:
                p.wait(12)
            except subprocess.TimeoutExpired:
                p.kill()
        status = p.wait()
        try:
            p.stdin.close()
        except BrokenPipeError:
            pass
        text = said.text()
        p.stdout.close()
        err.seek(0)
        errors = err.read().decode(errors="replace").replace("\r", "")
    took = time.monotonic() - began
    lines = text.splitlines()
    wanted = STOPS[how] if mode == "stop" else 0
    if o.backend == "qemu" and how != "kill":
        wanted = 0
    if status != wanted:
        problems.append(f"the VMM ended with status {status} instead of {wanted}")
    if mode != "stop":
        notes = [line for line in lines if line.startswith(("ok ", "FAIL "))] + notes
        if not any(line.startswith("DONE ") and line.endswith(" fail=0") for line in lines):
            problems.append("no DONE line without failures")
    problems += [line[:400] for line in notes if line.startswith("FAIL")]
    problems += [line[:300] for line in lines if line.startswith(("module ", "address "))]
    # What a writer says before it gives up. While the guest's kernel goes down its disks may refuse it.
    complaint = "/dev/" if mode != "stop" or how in ("kill", "quit") else " instead of write "
    problems += [line[:300] for line in lines if line.startswith("/dev/") and complaint in line]
    problems += [line[:300] for line in errors.splitlines() if "driver confused" in line or "bad request in queue" in line]
    flushed = newer = 0
    for i in range(DISKS):
        r = subprocess.run([o.judge, "check", place.disk(i), str(i), str(o.workers), str(o.sectors)], input=text,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, check=False)
        if r.returncode:
            problems.append(r.stdout.strip().replace("\n", "; ")[:800])
        else:
            words = r.stdout.split()
            flushed, newer = flushed + int(words[0]), newer + int(words[3])
    if flushed == 0:
        problems.append("no write was flushed")
    if mode != "stop" and newer:
        problems.append(f"{newer} sectors differ from what the guest wrote last")
    return problems, notes, flushed, newer, took, text + f"\n== the VMM, status {status}\n" + errors


def main():
    a = argparse.ArgumentParser(usage=__doc__)
    a.add_argument("-b", dest="backend", choices=("uvm", "qemu"), default="uvm")
    a.add_argument("-n", dest="starts", type=int, default=1)
    a.add_argument("-j", dest="jobs", type=int, default=1)
    a.add_argument("-c", dest="cpus", type=int, default=2)
    a.add_argument("-m", dest="megabytes", type=int, default=2048)
    a.add_argument("-t", dest="seconds", type=float, default=120)
    a.add_argument("-T", dest="tap")
    a.add_argument("-k", dest="kernel_arguments", default="")
    a.add_argument("-w", dest="workers", type=int)
    a.add_argument("-S", dest="sectors", type=int)
    a.add_argument("-o", dest="folder", type=pathlib.Path)
    a.add_argument("-s", dest="set", action="append", default=[])
    a.add_argument("mode", choices=tuple(SETTINGS))
    a.add_argument("how", nargs="*")
    o = a.parse_args()
    if (o.how and o.mode != "stop") or set(o.how) - set(STOPS):
        a.error("HOW is for stop: " + " ".join(STOPS))
    o.set = {k: int(v) if v.isdigit() else v for k, v in (s.split("=", 1) for s in o.set)}
    o.workers = o.workers or (2 if o.mode == "starts" else 4)
    o.sectors = o.sectors or (512 if o.mode == "starts" else 4096)
    o.folder = (o.folder or pathlib.Path(tempfile.mkdtemp(prefix="uvm-load-"))).resolve()
    o.folder.mkdir(parents=True, exist_ok=True)
    hows = o.how or list(STOPS)
    places, bad, times, flushed, newer = queue.Queue(), 0, [], 0, 0
    lock = threading.Lock()
    o.build = o.folder / "build"
    o.kernel = build(o.build)
    o.tool, o.judge = str(o.build / "tree/bin/tool"), str(o.build / "tree/init")
    all_places = [Place(i, o) for i in range(min(o.jobs, o.starts))]
    for place in all_places:
        places.put(place)

    def start(number):
        nonlocal bad, flushed, newer
        how = hows[number % len(hows)] if o.mode == "stop" else None
        place = places.get()
        try:
            problems, notes, f, n, took, text = one_start(place, o.mode, how, number)
        finally:
            places.put(place)
        name = f"{o.mode}-{number}" + (f"-{how}" if how else "")
        with lock:
            times.append(took)
            flushed, newer = flushed + f, newer + n
            if o.starts == 1:
                print("\n".join(notes), flush=True)
            if problems:
                bad += 1
                kept = o.folder / f"{name}.txt"
                kept.write_text(text + "\n" + "\n".join(notes))
                print(f"{name}: " + "\n    ".join(problems) + f"\n    ({kept})", flush=True)

    try:
        with concurrent.futures.ThreadPoolExecutor(o.jobs) as pool:
            list(pool.map(start, range(o.starts)))
    finally:
        for place in all_places:
            place.close()
    times.sort()
    print(f"{o.backend}, {o.mode}{' ' + ' '.join(hows) if o.mode == 'stop' else ''}, {o.cpus} CPUs, {DISKS} disks: {o.starts - bad} of "
          f"{o.starts} good, seconds: median {times[len(times) // 2]:.1f}, slowest {times[-1]:.1f}; {flushed} flushed writes on the "
          f"disks, {newer} sectors newer than the last flush")
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
