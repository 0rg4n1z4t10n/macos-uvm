# Direct boot: launchd with hw.osenvironment "restore", and one more boot each of our process 1 and the trimmed launchd.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
[ -f rec-base.cdr ] || image base BOOT_ARGS=serial=0; [ -f rec-trim.cdr ] || image trim PID1= TRIM=1 JOB=agent DISABLE=. BOOT_ARGS=serial=0
UVM_VMM_OSENV=restore boot trim restoreenv-log BOOT_ARGS="serial=3 -restore"; grep -a -E "boot-mode|environment starting|Early boot|ondemand|Doing boot" vm/serial.log | cut -c1-190 | head -40
UVM_VMM_OSENV=restore boot trim restoreenv-1 BOOT_ARGS="serial=0 -restore"
UVM_VMM_OSENV=recovery boot trim restore-2 BOOT_ARGS="serial=0 -restore"
for k in trim base; do boot $k $k-3 BOOT_ARGS=serial=0; done
