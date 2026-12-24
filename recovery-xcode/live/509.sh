# Only two disks of any kind come up. Is it the slot or the number, and how do their interrupts look?
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; export LIMIT=40 MEM=4G; truncate -s 100m e1.img e2.img e3.img
try() { local n=$1; shift; echo "== $n: $(up plain "$@" 2>&1 | tail -1)"; g 'ls /dev/disk? | tr "\n" " "; ioreg -w0 -c AppleVirtIOBlockStorageDevice | grep "AppleVirtIOBlockStorageDevice " | grep -c "!registered"' ; [ -z "$MORE" ] || g "$MORE"; down; }
MORE='ioreg -rw0 -c IOPCIDevice | grep -E "^\+-o|Interrupt|pcidebug|\"reg\"" | cut -c1-260; dmesg | tail -40 | cut -c1-200'
KARGS="serial=0 msgbuf=1048576" try "interrupts" e1.img e2.img e3.img; MORE=""
ENVS="SLOT0=4" try "slots 4 to 6" e1.img e2.img e3.img
KARGS="serial=0" ENVS="FRESH_MEMORY=0 UVM_VMM_PAGE_CHUNK= TRIM=0 UVM_VMM_DROP_CLASSES=" try "nothing changed in the kernel" e1.img e2.img e3.img
