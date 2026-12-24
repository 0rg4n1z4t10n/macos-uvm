# Which disks come up, by number and kind. A plain file, the runtime's device, a map.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; rt=$("$T/runtimedisk.sh"),ro; export LIMIT=40 MEM=4G; truncate -s 100m e1.img e2.img e3.img
try() { local n=$1; shift; echo "== $n: $(up plain "$@" 2>&1 | tail -1)"; g 'ls /dev/disk? | tr "\n" " "; ioreg -w0 -c AppleVirtIOBlockStorageDevice | grep "AppleVirtIOBlockStorageDevice " | grep -oE "!?registered.*busy.*,"' ; down; }
try "work" work.dmg
try "runtime" "$rt"
try "map" xcode/disk.map
try "work runtime" work.dmg "$rt"
try "3 empty files" e1.img e2.img e3.img
try "map work" xcode/disk.map work.dmg
