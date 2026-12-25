# Full builds as a layer: recovery's own boot disk, and a layer that stands in for /System/Library with macOS's libraries, the
# added files and the service list (control channel thread's "mount" and "libraries").
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; DEMAND=1 REST=1 "$T/mkmap.sh" rest cache jobs files 2>&1 | tail -1 | cut -c1-200; DEMAND=1 "$T/mkmap.sh" syslib syslib cache jobs files 2>&1 | tail -1 | cut -c1-200
export BOOT=rest SYSLIB=syslib; cp -c fresh.dmg work.dmg
simvm; rc=$?
g "mount | grep -E 'System/Library|uvmsyslib'; cat /var/run/uvm-layers/*; ls /System/Library/dyld | head; ls /System/Library/dyld | wc -l; sysctl vm.shared_region_pivot; tail -5 /var/run/uvm-disks.log"
g 'vmmap $$ 2> /dev/null | grep -i "shared cache" | head -3; ls /System/Library/PrivateFrameworks/MobileDevice.framework | head -3; launchctl list | wc -l; dmesg | grep -iE "shared_region|dyld|uvm-pid1" | tail -12'
[ $rc = 0 ] || { savelogs 706; tail -c 1500 log/706-serial.log; exit 1; }
g -t 1200 "/usr/local/uvm/app.sh device"; g -t 1200 "/usr/local/uvm/app.sh sim"
g -t 1000 "WAIT=900 /usr/local/uvm/simboot.sh" > log/boot706.txt; grep -E "^boot" log/boot706.txt; g -t 900 "/usr/local/uvm/app.sh test"; savelogs 706
