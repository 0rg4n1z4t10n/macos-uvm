# Our process 1 against Apple's launchd with only our agent as its job, plain and with its boot tasks trimmed; three boots each, interleaved.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
image uvm UNCOMPRESS=System/Library/dyld
for key in com.github.uvm.networking.interface-name.client uvm.test com.apple.security.cs.allow-jit com.apple.security.network.client com.apple.security.uvm-names-network-interfaces com.apple.uvm-test; do
  printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>%s</key><true/></dict></plist>' "$key" > ent.plist
  cp "$GITHUB_WORKSPACE/vmm/guest/build/lookup" ent-lookup; codesign -f -s - --entitlements ent.plist ent-lookup 2>/dev/null
  uc put ent-lookup /tmp/ent-lookup; uc exec -- /bin/chmod 755 /tmp/ent-lookup; uc exec --timeout 20 -- /tmp/ent-lookup localhost > ent.out 2>&1; echo "entitlement $key: exit $?, $(head -c 80 ent.out | tr '\n' ' ')"; uc exec -- /bin/rm /tmp/ent-lookup
done
image trim PID1= TRIM=1 JOB=agent DISABLE=. UNCOMPRESS=System/Library/dyld
image launchd PID1= EARLY= JOB=agent DISABLE=. UNCOMPRESS=System/Library/dyld
grep -a -E "boot-task|Early boot|Doing boot" vm/serial.log | cut -c1-170 | tail -40
L=$(mktemp -d); d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage vm/BaseSystem.cdr | awk 'NR==1 {print $1}'); v=$(python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}')
sudo mount -t apfs -o rdonly,nobrowse "/dev/$v" "$L"; strings -a "$L/sbin/launchd" | grep -i -E "restore|osenv|boot-mode|boot mode|recovery|on-demand|ondemand|upgrade|hw\.|kern\.|basesystem|base system" | sort -u | head -90; launchctl plist __TEXT,__config "$L/sbin/launchd" 2>/dev/null | grep -i -B8 -A3 "restore\|recovery\|BaseSystem" | grep -E "= \{|Perform|Require|Allow|Program" | cut -c1-120 | head -120 > log/launchd-tasks.txt; sudo umount "$L"; hdiutil detach "$d" > /dev/null
boot trim restore-a PID1= BOOT_ARGS="serial=3 -restore"; cp vm/serial.log log/serial-restore-full.log; grep -a -E "boot-mode|boot-task|Early boot|ondemand|on-demand|launchd.*restore" vm/serial.log | cut -c1-190 | head -60
t() { case $1 in uvm) boot uvm uvm-$2 ;; trim) boot trim trim-$2 PID1= ;; launchd) boot launchd launchd-$2 PID1= ;; restore) boot trim restore-$2 PID1= BOOT_ARGS="serial=3 -restore" ;; esac; }
for k in launchd restore uvm trim; do t $k b; done; for k in restore trim launchd uvm; do t $k c; done
