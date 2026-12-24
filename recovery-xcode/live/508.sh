# Only two virtio disks come up. What changes that: AHCI for the others, one processor, all drivers, MSI-X.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
grep -c 'EXTRADEV' "$B/direct-boot-x.sh"
down; export LIMIT=40 MEM=4G
try() { local n=$1; shift; echo "== $n: $(up plain "$@" 2>&1 | tail -1)"; g 'ls /dev/disk? | tr "\n" " "; ioreg -w0 -c AppleVirtIOBlockStorageDevice | grep "AppleVirtIOBlockStorageDevice " | grep -oE "!?registered.*busy.*,"' ; down; }
ENVS="EXTRADEV=ahci-hd" try "ahci" e1.img e2.img e3.img
CPUS=1 try "one cpu" e1.img e2.img e3.img
ENVS="TRIM=0" try "all drivers" e1.img e2.img e3.img
ENVS="DISKDEV=ahci-hd" try "root on ahci" e1.img e2.img e3.img
ENVS="VSOCK=1 UVM_VMM_LATE_CPUS=1" try "late cpus" e1.img e2.img e3.img
