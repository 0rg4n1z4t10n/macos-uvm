# Our process 1 against Apple's launchd with only our agent as its job, plain and with its boot tasks trimmed; three boots each, interleaved.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
image uvm
image trim PID1= TRIM=1 JOB=agent DISABLE=.
image launchd PID1= EARLY= JOB=agent DISABLE=.
grep -a -E "boot-task|Early boot|Doing boot" vm/serial.log | cut -c1-170 | tail -40
L=$(mktemp -d); d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage vm/BaseSystem.cdr | awk 'NR==1 {print $1}'); v=$(python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}')
sudo mount -t apfs -o rdonly,nobrowse "/dev/$v" "$L"; strings -a "$L/sbin/launchd" | grep -i -E "restore|osenv|boot-mode|boot mode|recovery|on-demand|ondemand|upgrade|hw\.|kern\.|basesystem|base system" | sort -u | head -90; launchctl plist __TEXT,__config "$L/sbin/launchd" 2>/dev/null | grep -i -B8 -A3 "restore\|recovery\|BaseSystem" | grep -E "= \{|Perform|Require|Allow|Program" | cut -c1-120 | head -120 > log/launchd-tasks.txt; sudo umount "$L"; hdiutil detach "$d" > /dev/null
boot trim restore-a PID1= BOOT_ARGS="serial=3 -restore"; cp vm/serial.log log/serial-restore-full.log; grep -a -E "boot-mode|boot-task|Early boot|ondemand|on-demand|launchd.*restore" vm/serial.log | cut -c1-190 | head -60
for v in b c; do boot uvm uvm-$v; boot trim trim-$v PID1=; boot launchd launchd-$v PID1=; boot trim restore-$v PID1= BOOT_ARGS="serial=3 -restore"; done
