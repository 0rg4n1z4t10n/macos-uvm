#!/usr/bin/env python3
"""windowed.py CTL VM JOBS START APP...: start only WindowServer and an app under launchd, and load a job of Apple's when a program looks up
its service in vain, as launchd's log says. JOBS is the folder of all job files on this side, START the labels to begin with, by commas, or a pattern that begins with ^.
The layer with the same files is /Volumes/apps in the guest. The end is a list of who asked for what. SERIAL
names the VM's serial log if launchd writes there."""
import os, pathlib, plistlib, re, subprocess, sys, time

ctl, vm, jobs, start, app = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3]), sys.argv[4].split(","), sys.argv[5:]
LOG = "/private/var/log/com.apple.xpc.launchd/launchd.log"
LOOKUP = re.compile(r"(?:failed|denied) lookup: name = ([^,]+),.*?requestor = ([^,\[]+)")


def guest(command, timeout=30):
    r = subprocess.run(["sudo", "python3", ctl, "--vsock", vm, "exec", "--timeout", str(timeout), "--", "/bin/bash", "-c", command],
                       capture_output=True, stdin=subprocess.DEVNULL)
    return r.returncode, r.stdout.decode("utf-8", "replace"), r.stderr.decode("utf-8", "replace")


names, files = {}, {}
for path in sorted(jobs.glob("*.plist")):
    job = plistlib.loads(path.read_bytes())
    files[job["Label"]] = path.name
    for name in job.get("MachServices") or {}:
        names.setdefault(name, job["Label"])
loaded, asked, t0 = [], {}, time.time()


def load(label, why):
    if label in loaded or label not in files:
        return
    loaded.append(label)
    st, out, err = guest("launchctl bootstrap system /private/var/tmp/jobs/%s" % files[label])
    print("%6.1f load %s, for %s%s" % (time.time() - t0, label, why, "" if st == 0 else ": %d %s" % (st, (out + err).strip()[-160:])), flush=True)


# launchd takes only files that are root's.
print(guest("mkdir -p /private/var/tmp/jobs && cp /Volumes/apps/jobs/* /private/var/tmp/jobs/ && chown -R 0:0 /private/var/tmp/jobs && chmod 644 /private/var/tmp/jobs/*; ls -la %s" % LOG)[1].strip()[-200:])
if start[0].startswith("^"):
    start = [label for label in files if re.search(",".join(start), label)]
print("%6.1f load %d jobs for the start: %s" % (time.time() - t0, len(start), " ".join(sorted(start))), flush=True)
loaded += [label for label in start if label in files]
for i in range(0, len(loaded), 20):
    st, out, err = guest("cd /private/var/tmp/jobs; for f in %s; do launchctl bootstrap system $f || echo \"  $f\"; done 2>&1" % " ".join(files[x] for x in loaded[i:i + 20]), 90)
    print((out + err).strip()[-1500:], flush=True)
seen, quiet, launched = 0, time.time(), False
while time.time() - t0 < 100 and (time.time() - quiet < 15 or not launched):
    if not launched and (time.time() - t0 > 20 or guest("/private/var/tmp/win ready")[0] == 0):
        launched = True
        print("%6.1f the window server %s; %s starts" % (time.time() - t0, "answers" if time.time() - t0 <= 20 else "doesn't answer", app[0].split("/")[-1]), flush=True)
        guest("cd /; (exec '%s' > /private/var/tmp/app.log 2>&1 < /dev/null &)" % "' '".join(app)); quiet = time.time()
    if os.environ.get("SERIAL"):
        out = "".join(open(os.environ["SERIAL"], errors="replace").readlines()[seen:])
    else:
        out = guest("tail -n +%d %s" % (seen + 1, LOG))[1]
    lines = out.splitlines(); seen += len(lines)
    for line in lines:
        m = LOOKUP.search(line)
        if m:
            who = asked.setdefault(m[1].strip(), {}); who[m[2].strip()] = who.get(m[2].strip(), 0) + 1
            if len(who) == 1 and sum(who.values()) == 1:
                quiet = time.time()
                if m[1].strip() in names:
                    load(names[m[1].strip()], "%s, which %s asks for" % (m[1].strip(), m[2].strip()))
    time.sleep(0.5)
name = app[0].split("/")[-1]
print("%6.1f quiet" % (time.time() - t0))
print(guest("ps -axo pid,etime,rss,stat,command | grep -v 'ps -axo\\|bash -c' | cut -c1-150")[1])
print("WINDOWS", guest("/private/var/tmp/win")[1][:3000])
print("APP'S OUTPUT", guest("tail -c 2500 /private/var/tmp/app.log")[1])
print("THE WINDOW SERVER'S JOB", guest("launchctl print system/com.apple.WindowServer | grep -v '^$' | head -60")[1])
print("LAUNCHD'S LOG", guest("grep -v 'failed lookup' %s | tail -40 | cut -c1-220" % LOG)[1])
print("CRASHES", guest("ls /Library/Logs/DiagnosticReports /private/var/root/Library/Logs/DiagnosticReports 2> /dev/null")[1][:600])
for service, who in sorted(asked.items(), key=lambda x: (name not in x[1], "WindowServer" not in x[1], x[0])):
    print("ASKED %-62s job %-46s by %s" % (service, names.get(service, "-"), ", ".join("%s %d" % x for x in who.items())))
print("LOADED", ",".join(loaded))
