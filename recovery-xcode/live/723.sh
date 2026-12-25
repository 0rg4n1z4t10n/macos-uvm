# The VMM tells the guest which disks can only be read (readonly-disks.patch); then the layer for /System/Library with kernel messages on, one command after another.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; git -C "$VMM/.." apply "$X/readonly-disks.patch" && make -C "$VMM/hv" > make.log 2>&1 || { tail make.log; exit 1; }
cp -c fresh.dmg work.dmg; export BOOT_ARGS="serial=3 delay_above_gb=1 nbuf=2048 max_valid_dma_addr=512 -v"
once rest syslib/disk.map:ro xcode/disk.map:ro "$("$T/runtimedisk.sh"):ro" work.dmg
for c in 'mount | cut -c1-120' 'cat /var/run/uvm-disks.log /var/run/uvm-layers/*' 'ls /System/Library/dyld | head -4' 'ls -l /uvm; ps ax | head -30'; do echo "-- $c"; g -t 20 "$c" 2>&1; done
sudo cat vm/serial.log > log/723-serial.log; tail -c 5000 log/723-serial.log | cut -c1-220; sudo grep -v "bad offset\|msr" vm/vmm.err | tail -5; down
