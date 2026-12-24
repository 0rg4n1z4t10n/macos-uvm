#!/usr/bin/env python3
"""Does each macOS version run in uvm-vmm as it should? One script for all of them.

  versions.py [--vmm DIR] [--out DIR] [--plan FILE] [--again] [BUILD ...]

Takes the builds of the plan (compat/test/plan.json) one after another, with one VM at a time, and
writes OUT/results/BUILD.json after each. A build that has a result is left out at the next call, so
a run that was cut off goes on where it stopped; --again repeats the ones that didn't pass.

A build passes when all of these do, each within its time limit:
  boot      the VM starts and our agent reports from inside
  command   a first command answers, and the system says it is the build that was asked for
  files     a file goes in, is copied inside, and comes back the same
  name      a name lookup finds an address
  web       a web server answers a request made by name
  shutdown  the guest halts when told to, and the VMM ends by itself
Its times (ready, command, web, shutdown) are kept as well. A build whose entry in the plan says what
it "waits" for is only named. BOOTS=n starts each build n times.

--vmm is a checkout with vmm/ built (uvm-vmm-core and the guest programs). Needs macOS, sudo for
the network card, and room for one base disk (KEEP=1 keeps them).
"""
import argparse, fcntl, hashlib, json, os, shutil, signal, statistics, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
CHECKS = ("boot", "command", "files", "name", "web", "shutdown")
NETKEY = "com.apple.security.uvm-names-network-interfaces"
WEB = ("captive.apple.com", "/hotspot-detect.html", "Success")


class Failed(Exception):
    pass


def run(argv, limit, env=None, cwd=None, log=None):
    """Runs a program with a time limit and returns what it printed."""
    p = subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         env=dict(os.environ, **(env or {})), cwd=cwd, start_new_session=True)
    try:
        out = p.communicate(timeout=limit)[0].decode("utf-8", "replace")
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGTERM)
        try:
            p.communicate(timeout=10)
        except subprocess.TimeoutExpired:
            pass
        raise Failed("no end after %d s: %s" % (limit, " ".join(argv)[:200]))
    if log:
        with open(log, "a") as f:
            f.write("$ %s\n%s\n" % (" ".join(argv), out))
    if p.returncode:
        raise Failed("%s ended with %d: %s" % (os.path.basename(argv[0]), p.returncode, out.strip()[-400:]))
    return out


class VM:
    def __init__(self, vmm, folder, log):
        self.ci, self.dir, self.log = os.path.join(vmm, "vmm", "ci"), folder, log
        self.ctl = ["sudo", sys.executable, os.path.join(self.ci, "uvmctl.py"), "--vsock", folder]

    def start(self, base, env, limit):
        """From the command that starts the VM to the agent's report."""
        shutil.rmtree(self.dir, ignore_errors=True)
        os.makedirs(os.path.join(self.dir, "vsock"))
        t0 = os.path.join(self.dir, "t0")
        wait = subprocess.Popen(self.ctl[1:] + ["wait-ready", "--t0", t0, "--timeout", str(limit)], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
        end = time.time() + 5
        while time.time() < end and not os.path.exists(os.path.join(self.dir, "vsock", "00000002.00001b9f")):
            time.sleep(0.05)
        self.began = time.time()
        with open(t0, "w") as f:
            f.write(repr(self.began))
        try:
            run([os.path.join(self.ci, "direct-boot.sh"), os.path.join(base, "disk.img"), self.dir], limit, dict({"NET": "1", "NETKEY": NETKEY}, **env), log=self.log)
            while wait.poll() is None:
                if not self.running():
                    raise Failed("the VMM ended before the guest was ready")
                time.sleep(0.2)
            line = wait.stdout.readline()
            if not line:
                raise Failed("not ready after %d s" % limit)
            return json.loads(line)["t"]
        finally:
            if wait.poll() is None:
                wait.terminate()
            wait.wait()

    def running(self):
        return subprocess.run(["pgrep", "-f", "uvm-vmm-core"], stdout=subprocess.DEVNULL).returncode == 0

    def guest(self, command, limit=30):
        return run(self.ctl + ["exec", "--timeout", str(limit), "--", "/bin/sh", "-c", command], limit + 10, log=self.log)

    def since(self):
        return round(time.time() - self.began, 2)

    def stop(self):
        if self.running():
            try:
                run([os.path.join(self.ci, "direct-boot.sh"), "--stop", self.dir], 60, log=self.log)
            except Failed as e:
                print("   ", e)


def check(vm, build, base, env, folder, limit):
    done, times = {}, {}

    def command():
        out = vm.guest("cat /System/Library/CoreServices/SystemVersion.plist; uname -r")
        times["command"] = vm.since()
        if "<string>%s</string>" % build["build"] not in out:
            raise Failed("another build answers: " + " ".join(out.split())[-300:])
        return out.split()[-1]

    def files():
        data, there, back = os.urandom(8 << 20), os.path.join(folder, "there"), os.path.join(folder, "back")
        with open(there, "wb") as f:
            f.write(data)
        run(vm.ctl + ["put", "--timeout", "60", there, "/private/var/tmp/uvm-test"], 70)
        vm.guest("cp /private/var/tmp/uvm-test /private/var/tmp/uvm-copy && sync")
        run(vm.ctl + ["get", "--timeout", "60", "/private/var/tmp/uvm-copy", back], 70)
        with open(back, "rb") as f:
            if hashlib.sha256(f.read()).digest() != hashlib.sha256(data).digest():
                raise Failed("the file came back changed")

    def name():
        out = vm.guest("for i in 1 2 3 4 5 6 7 8 9 10; do /usr/local/uvm/lookup %s && exit; sleep 1; done; exit 1" % WEB[0], 40)
        times["name"] = vm.since()
        return " ".join(out.split())[:200]

    def web():
        out = vm.guest("curl -s -m 20 http://%s%s" % WEB[:2], 40)
        times["web"] = vm.since()
        if WEB[2] not in out:
            raise Failed("another answer: " + out[:200])

    def shutdown():
        t = time.time()
        try:
            vm.guest("sync; kill -TERM 1", 10)
        except Failed:
            pass
        while vm.running():
            if time.time() - t > 30:
                raise Failed("the VMM still runs 30 s after the guest was told to halt")
            time.sleep(0.1)
        times["shutdown"] = round(time.time() - t, 2)

    try:
        for step in CHECKS:
            try:
                if step == "boot":
                    times["ready"], detail = round(vm.start(base, env, limit), 2), None
                else:
                    detail = locals()[step]()
                done[step] = {"ok": True, **({"detail": detail} if detail else {})}
            except Failed as e:
                done[step] = {"ok": False, "detail": str(e)}
                if step in ("boot", "command"):
                    break
    finally:
        vm.stop()
    return done, times


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--vmm", default=os.path.join(HERE, "..", ".."))
    ap.add_argument("--out", default="versions-out")
    ap.add_argument("--plan", default=os.path.join(HERE, "plan.json"))
    ap.add_argument("--again", action="store_true")
    ap.add_argument("builds", nargs="*")
    a = ap.parse_args()
    vmm, out = os.path.abspath(a.vmm), os.path.abspath(a.out)
    os.makedirs(os.path.join(out, "results"), exist_ok=True)
    lock = open(os.path.join(out, "lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        sys.exit("another run uses " + out)
    with open(a.plan) as f:
        plan = json.load(f)
    unknown = set(a.builds) - {b["build"] for b in plan}
    if unknown:
        sys.exit("not in the plan: " + ", ".join(sorted(unknown)))
    bad = 0
    for b in plan:
        if a.builds and b["build"] not in a.builds:
            continue
        if b.get("waits"):
            print("%-8s %-8s not run, waits for %s" % (b["version"], b["build"], b["waits"]))
            continue
        path = os.path.join(out, "results", b["build"] + ".json")
        old = json.load(open(path)) if os.path.exists(path) else None
        if old and (old["passed"] or not a.again):
            print("%-8s %-8s %s, from an earlier run" % (b["version"], b["build"], "passed" if old["passed"] else "FAILED"))
            bad += not old["passed"]
            continue
        result = dict(version=b["version"], build=b["build"], source=b["source"]["kind"], when=time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), passed=False, boots=[])
        folder = os.path.join(out, "work", b["build"])
        os.makedirs(folder, exist_ok=True)
        log = os.path.join(out, "results", b["build"] + ".log")
        base = os.path.join(folder, "base")
        try:
            if not os.path.exists(os.path.join(base, "boot-uuid")):
                t = time.time()
                run([os.path.join(HERE, "base.sh"), json.dumps(b["source"]), base], 3600, {"VMM": vmm}, log=log)
                result["base_seconds"] = round(time.time() - t)
            for n in range(int(os.environ.get("BOOTS", 1))):
                done, times = check(VM(vmm, os.path.join(folder, "vm"), log), b, base, b.get("env", {}), folder, b.get("limit", 120))
                result["boots"].append({"checks": done, "times": times})
            result["passed"] = all(len(x["checks"]) == len(CHECKS) and all(c["ok"] for c in x["checks"].values()) for x in result["boots"])
        except Failed as e:
            result["error"] = str(e)
        for f in ("serial.log", "vmm.err"):
            if os.path.exists(os.path.join(folder, "vm", f)):
                shutil.copy(os.path.join(folder, "vm", f), os.path.join(out, "results", "%s.%s" % (b["build"], f)))
        with open(path + ".new", "w") as f:
            json.dump(result, f, indent=1)
        os.replace(path + ".new", path)
        if not os.environ.get("KEEP"):
            shutil.rmtree(folder, ignore_errors=True)
        times = [x["times"].get("command") for x in result["boots"] if x["times"].get("command")]
        wrong = result.get("error") or "; ".join("%s: %s" % (k, c["detail"]) for x in result["boots"] for k, c in x["checks"].items() if not c["ok"])
        print("%-8s %-8s %s%s" % (b["version"], b["build"], "passed, first command after %.2f s" % statistics.median(times) if result["passed"] else "FAILED: ", "" if result["passed"] else wrong[:300]), flush=True)
        bad += not result["passed"]
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
