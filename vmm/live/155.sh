# amfid as nearly the only job of launchd on demand, started in the background while commands and the network go on: which jobs a Developer ID signed program needs, and when it runs.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
cp "$(ls -d ~/actions-runner/cached/externals/node2*/bin/node | tail -1)" node-dev
since() { python3 -c 'import sys, time; print("%6.2f s %s" % (time.time() - float(open("vm/t1").read()), sys.argv[1]))' "$1"; }
prep() { uc exec -- /bin/sh -c 'mkdir -p /Volumes/x; mount_tmpfs -s 700000000 /Volumes/x'; uc put node-dev /Volumes/x/n; }
node() { uc exec --timeout 20 -- /bin/sh -c 'cd /Volumes/x; rm -f node; cp n node; chmod 755 node; ./node --version 2>&1; echo " exit $?"' 2>&1 | tr '\n' ' '; }
over() {
  (python3 - <<'P'
import subprocess, time, os
t0 = time.time(); last = t0; worst = 0; fails = 0; n = 0; names = 0
while time.time() - t0 < 20:
    r = subprocess.run(["sudo", "python3", os.environ["GITHUB_WORKSPACE"] + "/vmm/ci/uvmctl.py", "--vsock", "vm", "exec", "--timeout", "5", "--", "/usr/local/uvm/lookup", "github.com"], capture_output=True, text=True)
    n += 1
    if r.returncode: fails += 1; print("  failed at %.1f s: %s" % (time.time() - t0, (r.stderr or r.stdout).strip()[-100:]))
    else: worst = max(worst, time.time() - last); last = time.time()
print("  %d lookups in new commands over 20 s, %d failed, longest gap %.2f s" % (n, fails, worst))
P
  ) & local w=$!
  sleep 2; python3 -c 'import time; print(time.time())' > vm/t1; uc exec --timeout 10 -- /bin/kill -USR1 1; wait $w; }
image amfid JOB="agent net dns" TRIM=1 KEEP='^com\.apple\.MobileFileIntegrity$' BOOT_ARGS=serial=0; grep -a "accept\|no room" vm/vm-up.out
prep; echo "before: $(node)"; over; uc exec --timeout 60 -- /bin/sh -c 'until launchctl list 2> /dev/null | grep -q "^[0-9].*MobileFileIntegrity"; do sleep 0.5; done'; since "amfid runs"; echo "amfid only: $(node)"; uc exec -- /bin/sh -c 'launchctl list; ps axo pid,ppid,etime,command'
for j in trustd notifyd securityd cfprefsd.xpc.daemon syslogd logd opendirectoryd; do
  uc exec -- /bin/sh -c "launchctl bootstrap system /System/Library/LaunchDaemons.uvm-disabled/com.apple.$j.plist 2>&1"; sleep 1; r=$(node); echo "+ $j: $r"; case $r in *"exit 0"*) break;; esac
done
uc exec -- /bin/sh -c 'launchctl list; ls /System/Library/LaunchDaemons.uvm-disabled | tr "\n" " "'
boot amfid amfid-time BOOT_ARGS=serial=0; prep; python3 -c 'import time; print(time.time())' > vm/t1; uc exec --timeout 10 -- /bin/kill -USR1 1
for i in $(seq 40); do since "$(node)"; [ $i -gt 12 ] && break; sleep 0.3; done
