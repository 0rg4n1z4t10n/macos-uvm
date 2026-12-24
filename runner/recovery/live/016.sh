# 016: our process 1 (vmm/guest, name lookups built in) with the layer disk.
# It boots with amfi_get_out_of_my_way=1, so the runner starting here says
# nothing about the ad hoc signing; 017 checks that under Apple's launchd.
cd "$OUT"; B=$VMM/ci
uc() { sudo python3 "$B/uvmctl.py" --vsock vm "$@"; }
"$B/vm-down.sh" > /dev/null 2>&1
rm -f vm/uvmrec.cdr; cp -c data.cdr vm/data.cdr
env WAIT=agent FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W PID1=uvm BOOT_TIMEOUT=120 BOOT_ARGS="serial=3 amfi_get_out_of_my_way=1" "$B/vm-up.sh" > vm/vm-up.out 2>&1
tail -3 vm/vm-up.out
uc --wait 20 ping | head -3
uc exec --timeout 60 -- /bin/sh -c 'mkdir -p /Volumes/uvmdata; for p in /dev/disk*s1 /dev/disk*s2; do /sbin/mount_hfs "$p" /Volumes/uvmdata 2>/dev/null && { echo "layer: mounted $p"; break; }; done; ls /Volumes/uvmdata | head; cat /etc/resolv.conf'
uc exec -i --timeout 1200 -- /bin/bash -s < "$GITHUB_WORKSPACE/runner/recovery/ci/vmtest.sh"
"$B/vm-down.sh"
echo "016 done"
