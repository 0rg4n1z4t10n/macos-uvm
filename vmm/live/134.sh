# Direct boot: launchd's restore mode, which it reads from hw.osenvironment, against 132's; and its own strings and boot tasks about it.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
export UNCOMPRESS=System/Library/dyld NETKEY=$KEY KCBOOT=1
[ -f rec-base.cdr ] || image base BOOT_ARGS=serial=0; [ -f rec-trim.cdr ] || image trim PID1= TRIM=1 JOB=agent DISABLE=. BOOT_ARGS=serial=0
L=$(mktemp -d); d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage vm/BaseSystem.cdr | awk 'NR==1 {print $1}'); v=$(python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}')
sudo mount -t apfs -o rdonly,nobrowse "/dev/$v" "$L"; strings -a "$L/sbin/launchd" | grep -i -E "restore|osenv|boot-mode|boot mode|recovery|on-demand|ondemand|upgrade|hw\.|kern\.|basesystem|base system" | sort -u | head -90; launchctl plist __TEXT,__config "$L/sbin/launchd" 2>/dev/null | grep -i -B8 -A3 "restore\|recovery\|BaseSystem" | grep -E "= \{|Perform|Require|Allow|Program" | cut -c1-120 | head -120 > log/launchd-tasks.txt; sudo umount "$L"; hdiutil detach "$d" > /dev/null

UVM_VMM_OSENV=recovery boot trim restore-log BOOT_ARGS="serial=3 -restore"; cp vm/serial.log log/serial-restore-full.log; grep -a -E "boot-mode|boot-task|Early boot|ondemand|on-demand|launchd.*restore" vm/serial.log | cut -c1-190 | head -60; uc exec -- /usr/sbin/sysctl hw.osenvironment
UVM_VMM_OSENV=recovery boot trim restore-1 BOOT_ARGS="serial=0 -restore"
for k in base trim; do boot $k $k-2 BOOT_ARGS=serial=0; done
