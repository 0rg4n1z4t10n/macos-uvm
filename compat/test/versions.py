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
  layer     a second disk is mounted as a layer, and a program in it runs by its name
  name      a name lookup finds an address
  web       a web server answers a request made by name
  shutdown  the guest halts when told to, and the VMM ends by itself
Its times (ready, command, web, shutdown) are kept as well. A build whose entry in the plan says what
it "waits" for is only named. BOOTS=n starts each build n times (3 unless said otherwise). QUICK=1 leaves out
what is described next, SEARCH=0 only its last part, LIMIT=n sets the seconds for a start.

It starts with direct-boot.sh's own settings. If a build doesn't come up with them, it is tried again with every
change to its kernel off, and then with each change off alone, so the result names the one that doesn't fit. If it never comes up, a last start keeps the kernel's
messages in BUILD.verbose.serial.log.

--vmm is a checkout with vmm/ built (uvm-vmm-core and the guest programs). Needs macOS, sudo for
the network card, and room for one base disk (KEEP=1 keeps them).
"""
import argparse, fcntl, hashlib, json, os, shutil, signal, statistics, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
CHECKS = ("boot", "command", "files", "layer", "name", "web", "shutdown")
# direct-boot.sh's settings that change the kernel or its start, and their value for off.
CHANGES = [("kexts", {"UVM_VMM_KEXTS": ""}), ("trim", {"TRIM": "0", "UVM_VMM_KEXTS": ""}), ("linkedit", {"UVM_VMM_LINKEDIT": ""}),
           ("lowmem", {"UVM_VMM_LOWMEM": ""}), ("set", {"UVM_VMM_SET": ""}), ("fast-ipi", {"UVM_VMM_FAST_IPI": ""}),
           ("clock-later", {"UVM_VMM_CLOCK_LATER": ""}), ("keep-kld", {"UVM_VMM_KEEP_KLD": ""}), ("fresh-panic", {"UVM_VMM_FRESH_PANIC": ""}),
           ("whole-nest", {"UVM_VMM_WHOLE_NEST": ""}), ("read-now", {"UVM_VMM_READ_NOW": ""}), ("pages-later", {"UVM_VMM_PAGES_LATER": "", "UVM_VMM_PAGES_PRIORITY": ""}),
           ("page-chunk", {"UVM_VMM_PAGE_CHUNK": ""}), ("fresh-memory", {"FRESH_MEMORY": "0"}), ("cache-later", {"UVM_VMM_CACHE_LATER": "0"}),
           ("boot-args", {"BOOT_ARGS": "serial=0 keepsyms=1"})]
PLAIN = {k: v for _, change in CHANGES for k, v in change.items()}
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
            run([os.path.join(self.ci, "direct-boot.sh"), os.path.join(base, "disk.img"), self.dir], limit,
                dict({"NET": "1", "NETKEY": NETKEY, "DISKS": os.path.join(base, "layer.cdr") + ":ro", "MORE_BOOT_ARGS": "uvm.layers=1"}, **env), log=self.log)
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


def check(vm, build, base, env, folder, limit, steps=CHECKS):
    done, times, answers = {}, {}, []

    def command():
        out = vm.guest("cat /System/Library/CoreServices/SystemVersion.plist")
        times["command"] = vm.since()
        if "<string>%s</string>" % build["build"] not in out:
            raise Failed("another build answers: " + " ".join(out.split())[-300:])

    def files():
        data, there, back = os.urandom(8 << 20), os.path.join(folder, "there"), os.path.join(folder, "back")
        with open(there, "wb") as f:
            f.write(data)
        run(vm.ctl + ["put", "--timeout", "60", there, "/private/var/tmp/uvm-test"], 70)
        vm.guest("cp /private/var/tmp/uvm-test /private/var/tmp/uvm-copy && sync")
        try:
            run(vm.ctl + ["get", "--timeout", "60", "/private/var/tmp/uvm-copy", back], 70)
        except Failed:
            vm.guest("cksum /private/var/tmp/uvm-test /private/var/tmp/uvm-copy")
            run(["cksum", there], 10, log=vm.log)
            for _ in range(2):
                subprocess.run(["sudo", sys.executable, os.path.join(os.path.dirname(os.path.abspath(__file__)), "frames.py"), vm.ci, vm.dir, "/private/var/tmp/uvm-copy", there],
                               stdout=open(vm.log, "a"), stderr=subprocess.STDOUT, timeout=90)
            raise
        with open(back, "rb") as f:
            if hashlib.sha256(f.read()).digest() != hashlib.sha256(data).digest():
                raise Failed("the file came back changed")

    def layer():
        out = vm.guest("uvm-layer-hello")
        times["layer"] = vm.since()
        if "from the layer" not in out:
            raise Failed("another answer: " + out[:200])

    def name():
        out = vm.guest("/usr/local/uvm/lookup -t %s; true" % WEB[0], 50)
        times["name"] = vm.since()
        answers.append(out)
        if "lookup (" not in out:
            # For the log: what the guest's own programs say of the network.
            vm.guest("cat /var/run/uvm-*.txt /etc/resolv.conf; ifconfig -a; netstat -rn; if ifconfig en0; then g=`sed -n 's/^nameserver //p' /etc/resolv.conf`; "
                     "for a in $g 1.1.1.1; do ping -c 2 -t 3 $a; done; /usr/local/uvm/uvm-init dns -v --socket /private/var/tmp/d 2>&1 & sleep 1; "
                     "DNSSD_UDS_PATH=/private/var/tmp/d RES_OPTIONS=debug /usr/local/uvm/lookup %s; kill $!; netstat -s -p udp; else ioreg -w 200 -rc IONetworkController | head -70; "
                     "n=/usr/local/uvm/uvm-net; [ -x $n ] || n=/usr/local/uvm/uvm-init; $n net en0 --timeout 5000 & sleep 7; kill $!; fi; true" % WEB[0], 60)
            raise Failed("no address: " + out[:200])

    def web():
        if "answer HTTP/" not in answers[0]:
            raise Failed("no answer: " + answers[0][-200:])
        times["web"] = times["name"]
        # The recovery systems of 10.9 and 10.10 have no curl.
        out = vm.guest("if [ -x /usr/bin/curl ]; then curl -s -m 20 http://%s%s; else echo has no curl; fi" % WEB[:2], 40)
        if WEB[2] not in out and "has no curl" not in out:
            raise Failed("another answer: " + out[:200])
        return "with curl" if WEB[2] in out else "without curl"

    def shutdown():
        t, halt = time.time(), int(os.environ.get("HALT") or build.get("halt", 30))
        run(vm.ctl + ["shutdown"], 15, log=vm.log)
        while vm.running():
            if time.time() - t > halt:
                raise Failed("the VMM still runs %d s after the guest was told to halt" % halt)
            time.sleep(0.1)
        times["shutdown"] = round(time.time() - t, 2)

    try:
        for step in steps:
            try:
                if step == "boot":
                    times["ready"], detail = round(vm.start(base, env, limit), 2), None
                else:
                    detail = locals()[step]()
                done[step] = {"ok": True, **({"detail": detail} if detail else {})}
            except Failed as e:
                done[step] = {"ok": False, "detail": str(e)}
                if step in ("boot", "command"):
                    serial, n = os.path.join(vm.dir, "serial.log"), len(glob.glob(vm.log[:-4] + ".stopped*"))
                    if os.path.exists(serial) and n < 4:
                        shutil.copy(serial, "%s.stopped%d.serial.log" % (vm.log[:-4], n))
                    break
    finally:
        vm.stop()
    return done, times


def keep(folder, out, build, what):
    for f in ("serial.log", "vmm.err"):
        if os.path.exists(os.path.join(folder, "vm", f)):
            shutil.copy(os.path.join(folder, "vm", f), os.path.join(out, "results", "%s.%s%s" % (build, what, f)))


def make_layer(base):
    """A small HFS+ disk that adds one command."""
    top = os.path.join(base, "layer")
    os.makedirs(os.path.join(top, "bin"), exist_ok=True)
    with open(os.path.join(top, "uvm-layer.json"), "w") as f:
        json.dump({"path": ["bin"]}, f)
    hello = os.path.join(top, "bin", "uvm-layer-hello")
    with open(hello, "w") as f:
        f.write("#!/bin/sh\necho from the layer\n")
    os.chmod(hello, 0o755)
    run(["hdiutil", "create", "-quiet", "-ov", "-fs", "HFS+", "-volname", "uvmtest", "-size", "16m", "-layout", "GPTSPUD", "-format", "UDTO", "-srcfolder", top, os.path.join(base, "layer")], 120)


def find_change(vm, b, base, folder, limit):
    """The changes without which a build that needs PLAIN comes up."""
    good = []
    for what, off in CHANGES:
        done, _ = check(vm, b, base, dict(b.get("env") or {}, **off), folder, limit, ("boot", "command"))
        if len(done) == 2 and all(x["ok"] for x in done.values()):
            good.append(what)
    return good


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--vmm", default=os.path.join(HERE, "..", ".."))
    ap.add_argument("--out", default="versions-out")
    ap.add_argument("--plan", default=os.path.join(HERE, "plan.json"))
    ap.add_argument("--again", action="store_true")
    ap.add_argument("builds", nargs="*")
    a = ap.parse_args()
    if "BOOT_ARGS" in os.environ:  # "serial=3+debug=8": an item of session.json has no spaces inside a setting
        os.environ["BOOT_ARGS"] = os.environ["BOOT_ARGS"].replace("+", " ")
    vmm, out = os.path.abspath(a.vmm), os.path.abspath(a.out)
    os.makedirs(os.path.join(out, "results"), exist_ok=True)
    if a.builds == ["uvm"]:  # not a build of the plan: uvm itself, with VERSIONS=15.0+20B29
        began = time.time()
        with open(os.path.join(out, "results", "uvm.log"), "w") as log:
            code = subprocess.call([os.path.join(HERE, "..", "ci", "uvm-check.sh"), os.path.join(out, "uvm")] + os.environ.get("VERSIONS", "").replace("+", " ").split(),
                                   stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
        with open(os.path.join(out, "results", "uvm.json"), "w") as f:
            json.dump({"passed": code == 0, "seconds": round(time.time() - began)}, f)
        sys.exit(code)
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
            if not os.path.exists(os.path.join(base, "layer.cdr")):
                make_layer(base)
            vm, limit, env = VM(vmm, os.path.join(folder, "vm"), log), int(os.environ.get("LIMIT", b.get("limit", 60))), b.get("env") or {}

            def boots(env):
                all_ = []
                for n in range(int(os.environ.get("BOOTS", 3))):
                    done, times = check(vm, b, base, env, folder, limit)
                    all_.append({"checks": done, "times": times})
                    if n == 0 and not done.get("command", {}).get("ok"):
                        break
                return all_

            passed = lambda all_: all(len(x["checks"]) == len(CHECKS) and all(c["ok"] for c in x["checks"].values()) for x in all_)
            result["boots"] = boots(env)
            result["settings"] = "default"
            if not result["boots"][-1]["checks"].get("command", {}).get("ok") and not os.environ.get("QUICK"):
                keep(folder, out, b["build"], "default.")
                result["default"] = result["boots"]
                result["boots"], result["settings"] = boots(dict(env, **PLAIN)), "every kernel change off"
                if result["boots"][-1]["checks"].get("command", {}).get("ok"):
                    if os.environ.get("SEARCH") != "0":
                        result["runs_without"] = find_change(vm, b, base, folder, min(limit, 10 + 3 * result["boots"][0]["times"]["ready"]))
                else:
                    check(vm, b, base, dict(env, **dict(PLAIN, BOOT_ARGS="serial=3 debug=8 -v keepsyms=1")), folder, limit, ("boot", "command"))
                    keep(folder, out, b["build"], "verbose.")
            result["passed"] = passed(result["boots"])
        except Failed as e:
            result["error"] = str(e)
        else:
            keep(folder, out, b["build"], "")
        with open(path + ".new", "w") as f:
            json.dump(result, f, indent=1)
        os.replace(path + ".new", path)
        if not os.environ.get("KEEP"):
            shutil.rmtree(folder, ignore_errors=True)
        times = [x["times"].get("command") for x in result["boots"] if x["times"].get("command")]
        wrong = result.get("error") or "; ".join("%s: %s" % (k, c["detail"]) for x in result["boots"] for k, c in x["checks"].items() if not c["ok"])
        print("%-8s %-8s %s%s" % (b["version"], b["build"], "passed with %s, first command after %.2f s" % (result["settings"], statistics.median(times)) if result["passed"] else "FAILED: ", "" if result["passed"] else wrong[:300]) + (", comes up without: " + ", ".join(result["runs_without"]) if "runs_without" in result else ""), flush=True)
        bad += not result["passed"]
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
