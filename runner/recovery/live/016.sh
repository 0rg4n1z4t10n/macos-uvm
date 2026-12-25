# 016: our process 1 (vmm/guest: name lookups, mounts layer disks) with the
# layer disk and macOS's signing checks on, so the ad hoc signed runner meets
# Recovery's library check here; 017 repeats it under Apple's launchd.
cd "$OUT"; B=$VMM/ci
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
"$B/vm-down.sh" > /dev/null 2>&1
rm -f vm/uvmrec.cdr; cp -c data.cdr vm/data.cdr
env WAIT=agent FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W PID1=uvm BOOT_TIMEOUT=120 BOOT_ARGS="serial=3" "$B/vm-up.sh" > vm/vm-up.out 2>&1
tail -3 vm/vm-up.out
uc --wait 20 ping | head -3
uc exec --timeout 60 -- /bin/sh -c 'for i in $(seq 30); do [ -e /Volumes/uvmdata/runner-env.sh ] && break; sleep 1; done; echo "layer disk after $i s"; cat /private/var/run/uvm-disks.txt 2>/dev/null
[ -e /Volumes/uvmdata/runner-env.sh ] || { mkdir -p /Volumes/uvmdata; for p in /dev/disk*s1 /dev/disk*s2; do /sbin/mount_hfs "$p" /Volumes/uvmdata 2>/dev/null && { echo "layer: mounted $p by hand"; break; }; done; }
cat /etc/resolv.conf'
uc exec -i --timeout 1200 -- /bin/bash -s < "$GITHUB_WORKSPACE/runner/recovery/ci/vmtest.sh"
"$B/vm-down.sh"
echo "016 done"
