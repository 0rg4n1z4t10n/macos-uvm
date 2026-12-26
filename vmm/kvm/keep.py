#!/usr/bin/env python3
"""Guest after guest in one kept VM (vmm/hv/keep): each must start as in a new one and find nothing of the one before.

  keep.py [-c CPUS] [-m MEGABYTES] [-n STARTS] [-o FOLDER] marks|starts|keepers

marks    guests that put a mark into memory, registers and devices and end in five ways; after each, a guest looks, and what it
         finds is compared with what the first guest of a new VM finds; between them the keeper's own memory is searched
starts   STARTS guests of the test kernel, one after the other; the keeper must not grow
keepers  who shares a keeper: not another job, name or user, and nobody with UVM_VMM_KEEP=0; one guest at a time
"""
import argparse, os, pathlib, re, signal, subprocess, sys, tempfile, time

HERE = pathlib.Path(__file__).resolve().parent
MARK = (0x5EC2E7F1D08B).to_bytes(6, "little")
SECRET = b"told-to-one-guest-only"
bad = []


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        bad.append(what)


class Vm:
    def __init__(self, args, out, name="test", **env):
        self.cpus, self.memory, self.out = args.cpus, args.memory, out
        self.vmm = os.environ.get("UVM_VMM", str(HERE / "../hv/build/uvm-vmm-core"))
        self.env = {k: v for k, v in os.environ.items() if not k.startswith(("GITHUB_", "RUNNER_", "UVM_VMM_KEEP"))}
        self.env |= {"UVM_VMM_KEEP": name, "UVM_VMM_KEEP_CHECK": "1", "UVM_VMM_KEEP_IDLE": "60"} | env
        self.log = b""

    def command(self, words, cpus=None):
        for d in ("a", "b"):
            with open(self.out / f"disk-{d}", "wb") as f:
                f.truncate(1 << 20)
        return [self.vmm, "-A", "-c", str(cpus or self.cpus), "-m", f"{self.memory}M", "-U", "5a6b7c8d-0123-4567-89ab-cdef01234567", "-s", "0:0,hostbridge", "-s", "31,lpc", "-l", "com1,stdio",
                "-s", f"4,ahci-hd,{self.out}/disk-a", "-s", "5,virtio-rnd", "-s", f"6,virtio-blk,{self.out}/disk-b",
                "-f", f"multiboot,{self.out}/build/testkernel,,kvm {words}"]

    def start(self, words, cpus=None, **env):
        return subprocess.Popen(self.command(words, cpus), env=self.env | env, stdin=subprocess.DEVNULL,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT)

    def run(self, words, cpus=None, sig=None, **env):
        """The guest's output and the VMM's status; SIG is sent once the guest says DONE."""
        p, text, limit = self.start(words, cpus, **env), b"", time.time() + 100
        os.set_blocking(p.stdout.fileno(), False)
        while time.time() < limit:
            piece = p.stdout.read()
            if piece:
                text += piece
            if sig and b"DONE" in text and text.endswith(b"\n"):
                time.sleep(0.3)
                p.send_signal(sig)
                sig = None
            if piece == b"":
                break
            if piece is None:
                time.sleep(0.005)
        else:
            p.kill()
            text += b"\nTIMED OUT\n"
        return text.decode(errors="replace").replace("\r", ""), p.wait()


def keepers():
    found = {}
    for d in pathlib.Path("/proc").glob("[0-9]*"):
        try:
            words = (d / "cmdline").read_bytes().split(b"\0")
            if words[0] == b"uvm-keeper" and (d / "stat").read_text().rsplit(")", 1)[1].split()[0] != "Z":
                found[int(d.name)] = words[4].decode()
        except OSError:
            pass
    return found


def log_of(pid):
    try:
        return pathlib.Path(os.readlink(f"/proc/{pid}/fd/900")).read_text()
    except OSError:
        return ""


def keeper_log():
    folder = pathlib.Path(f"/tmp/uvm-keeper-{os.geteuid()}")
    logs = sorted(folder.glob("*.log"), key=lambda p: p.stat().st_mtime)
    return logs[-1].read_text() if logs else ""


def search(pid, words):
    """How often each of WORDS is in the memory of a process."""
    count = dict.fromkeys(words, 0)
    where = []
    with open(f"/proc/{pid}/maps") as maps, open(f"/proc/{pid}/mem", "rb", 0) as mem:
        for line in maps:
            span, rights, *_ = line.split()
            a, b = (int(x, 16) for x in span.split("-"))
            if "r" not in rights or "[v" in line:
                continue
            try:
                mem.seek(a)
                data = mem.read(b - a)
            except OSError:
                continue
            for w in words:
                n = data.count(w)
                count[w] += n
                if n:
                    where.append(f"{line.strip()} at {data.find(w):#x}")
    return count, where


def looks(text):
    return [l for l in text.splitlines() if l.startswith("look ")]


def differences(a, b):
    return [f"  {x}\n  {y}" for x, y in zip(a, b) if x != y] + (["  one has more lines"] if len(a) != len(b) else [])


def marks(args, out):
    look = "look only=smp-start"
    alone = Vm(args, out, "0")
    new, status = alone.run(look)
    (out / "new.txt").write_text(new)
    again, _ = alone.run(look)
    check(status == 0 and len(looks(new)) > 100, f"a guest in a new VM looks around: {len(looks(new))} lines")
    first = differences(looks(new), looks(again))
    check(not first, "two guests in new VMs of their own find the same" + "".join("\n" + d for d in first[:9]))
    control, _ = alone.run("leave=off look=again only=smp-start,leave-marks")
    (out / "control.txt").write_text(control)
    seen = looks(control.split("look again")[-1])
    marked = [l for l in seen if "8bd0f1e7" in l.replace(" ", "") or "5ec2e7f1d08b" in l or "e7f1d08b" in l]
    found = differences(looks(new)[:len(seen)], seen)
    check(len(marked) > 20 and len(found) > 40, f"the look sees what is left on purpose: {len(marked)} lines with marks, {len(found)} differ")

    vm = Vm(args, out, "marks", UVM_SECRET=SECRET.decode())
    pid = None
    for n, (how, sig, want) in enumerate([("off", None, 0), ("reset", None, 2), ("triple", None, 3), ("hang", signal.SIGQUIT, 0),
                                          ("hang", signal.SIGKILL, -9), ("off", None, 0)]):
        text, status = vm.run(f"leave={how} only=smp-start,leave-marks secret={SECRET.decode()}", sig=sig)
        (out / f"leave-{n}.txt").write_text(text)
        check(status == want and "all marked" in text, f"guest {how}{' and ' + sig.name if sig else ''}: status {status}" + ("" if status == want else "\n" + text[-1500:]))
        for _ in range(100):
            if keeper_log().count(" ended with ") == 2 * n + 1:
                break
            time.sleep(0.05)
        k = {p for p, key in keepers().items() if key.startswith("marks|")}
        pid = pid or next(iter(k), None)
        check(k == {pid}, f"the same keeper as before: {k}")
        if not k:
            break
        count, where = search(pid, [MARK, SECRET])
        check(not any(count.values()), f"the keeper's memory holds nothing of the guest: {list(count.values())}" + "".join("\n  " + w for w in where[:9]))
        text, status = vm.run(look, UVM_SECRET="")
        (out / f"look-{n}.txt").write_text(text)
        found = differences(looks(new), looks(text))
        check(status == 0 and not found, f"the next guest finds what a guest in a new VM finds, {len(looks(text))} lines" + "".join("\n" + d for d in found[:12]))
    log = keeper_log()
    print("\n".join("     " + l for l in log.splitlines()))
    check("still open" not in log and "didn't end" not in log, "nothing is left open")


def numbers(pid):
    status = pathlib.Path(f"/proc/{pid}/status").read_text()
    return {"kB": int(re.search(r"VmRSS:\s+(\d+)", status)[1]), "threads": int(re.search(r"Threads:\s+(\d+)", status)[1]),
            "files": len(os.listdir(f"/proc/{pid}/fd")), "mappings": len(pathlib.Path(f"/proc/{pid}/maps").read_text().splitlines())}


def starts(args, out):
    vm, seen, times, failed = Vm(args, out, "starts"), [], [], 0
    for i in range(args.starts):
        began = time.time()
        text, status = vm.run("quiet skip=smp-init-again")
        times.append(time.time() - began)
        if status != 0 or not re.search(r"^DONE pass=[1-9]\d* fail=0 ", text, re.M):
            failed += 1
            (out / f"start-{i}.txt").write_text(text)
            if failed <= 3:
                print(f"start {i}: status {status}\n{text[-1200:]}")
            if failed == 5:
                break
        pid = next((p for p, key in keepers().items() if key.startswith("starts|")), None)
        seen.append((pid, numbers(pid) if pid else {}))
        if i in (0, 1, 9) or i % 25 == 24:
            print(f"     after {i + 1}: {seen[-1]}", flush=True)
    times.sort()
    alone = Vm(args, out, "0")
    quick = {}
    for name, v in (("new", alone), ("kept", vm)):
        for _ in range(9):
            began = time.time()
            v.run("quiet only=nothing")
            quick.setdefault(name, []).append(time.time() - began)
    print("     a guest that does nothing, start to end, median of 9: " + ", ".join(f"{k} {sorted(t)[4] * 1000:.0f} ms" for k, t in quick.items()))
    check(failed == 0, f"{args.starts - failed} of {args.starts} starts good, median {times[len(times) // 2]:.2f} s")
    check(len({p for p, _ in seen}) == 1, f"all in one keeper: {({p for p, _ in seen})}")
    if len(seen) > 20 and seen[-1][1]:
        a, b = seen[9][1], seen[-1][1]
        check(b["threads"] <= a["threads"] and b["files"] <= a["files"] and b["kB"] < a["kB"] + 4096 and b["mappings"] < a["mappings"] + 20,
              f"it doesn't grow: {a} after 10, {b} after {len(seen)}")
    log = keeper_log()
    check("still open" not in log and "didn't end" not in log, "nothing is left open" + "".join("\n  " + l for l in log.splitlines() if "still open" in l)[:900])


def who(args, out):
    quick = "quiet only=cpuid*"
    base = set(keepers())
    one = Vm(args, out, "who", RUNNER_TRACKING_ID="job-1", GITHUB_RUN_ID="7")

    def after(vm, **env):
        before = set(keepers())
        text, status = vm.run(quick, **env)
        check(status == 0, f"a guest runs, status {status}" + ("" if status == 0 else "\n" + text[-800:]))
        return set(keepers()) - before

    first = after(one)
    check(len(first) == 1, f"the first guest starts a keeper: {first}")
    check(not after(one), "the second of the same job uses it")
    check(len(after(one, RUNNER_TRACKING_ID="job-2")) == 1, "another job gets its own")
    check(len(after(one, GITHUB_RUN_ID="8")) == 1, "another run gets its own")
    check(len(after(one, UVM_VMM_KEEP="other")) == 1, "another name gets its own")
    check(not after(one, UVM_VMM_KEEP="0"), "UVM_VMM_KEEP=0: none")
    check(not after(one, UVM_VMM_KEEP=""), "without UVM_VMM_KEEP: none")
    long = one.start("quiet only=nothing stay")
    time.sleep(1.5)
    began = time.time()
    (out / "second").mkdir(exist_ok=True)
    (out / "second/build").symlink_to(out / "build")
    text, status = Vm(args, out / "second", "who", RUNNER_TRACKING_ID="job-1", GITHUB_RUN_ID="7").run(quick)
    check(status == 0 and time.time() - began < 20 and long.poll() is None,
          f"a second guest at the same time runs on its own: status {status} after {time.time() - began:.1f} s, the first {long.poll()}" + ("" if status == 0 else "\n" + text[-600:]))
    long.send_signal(signal.SIGQUIT)
    try:
        status = long.wait(20)
    except subprocess.TimeoutExpired:
        long.kill()
        status = "none"
    check(status == 0, f"SIGQUIT reaches a kept guest: status {status}")
    check(not after(one), "and the keeper takes the next")
    if os.geteuid() != 0 and subprocess.run(["sudo", "-n", "true"], capture_output=True).returncode == 0:
        before = set(keepers())
        r = subprocess.run(["sudo", "-n", "env", *(f"{k}={v}" for k, v in one.env.items()), *one.command(quick)], stdin=subprocess.DEVNULL, capture_output=True)
        check(r.returncode == 0 and len(set(keepers()) - before) == 1, f"another user gets their own, status {r.returncode}")
        folder = pathlib.Path(f"/tmp/uvm-keeper-{os.geteuid()}")
        r = subprocess.run(["sudo", "-n", "-u", "nobody", "ls", str(folder)], capture_output=True)
        check(r.returncode != 0, "nobody else can enter the keepers' folder")
    subprocess.run(["sudo", "-n", "kill", "-9", *(str(p) for p in set(keepers()) - base)], capture_output=True)


def main():
    a = argparse.ArgumentParser(usage=__doc__)
    a.add_argument("-c", "--cpus", type=int, default=4)
    a.add_argument("-m", "--memory", type=int, default=512)
    a.add_argument("-n", "--starts", type=int, default=100)
    a.add_argument("-o", "--out")
    a.add_argument("what", choices=["marks", "starts", "keepers"])
    args = a.parse_args()
    out = pathlib.Path(args.out or tempfile.mkdtemp(prefix="keep."))
    out.mkdir(parents=True, exist_ok=True)
    out = out.resolve()
    subprocess.run(["make", "-s", "-C", str(HERE / "testkernel"), f"OUT={out}/build"], check=True)
    for f in pathlib.Path(f"/tmp/uvm-keeper-{os.geteuid()}").glob("*.log"):
        f.unlink()
    {"marks": marks, "starts": starts, "keepers": who}[args.what](args, out)
    print(f"{len(bad)} failed; output in {out}")
    sys.exit(bool(bad))


main()
