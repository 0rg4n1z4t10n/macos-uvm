# Only two disks of any kind come up. The kernel arguments and the loader's memory shortcuts, one by one.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down; export LIMIT=40 MEM=4G
try() { local n=$1; shift; echo "== $n: $(up plain "$@" 2>&1 | tail -1)"; g 'ls /dev/disk? | tr "\n" " "; ioreg -w0 -c AppleVirtIOBlockStorageDevice | grep "AppleVirtIOBlockStorageDevice " | grep -c "!registered"' ; down; }
KARGS="serial=0" try "no memory arguments" e1.img e2.img e3.img
KARGS="serial=0 delay_above_gb=1 keepsyms=1" try "without max_valid_dma_addr" e1.img e2.img e3.img
ENVS="FRESH_MEMORY=0 UVM_VMM_PAGE_CHUNK=" try "no shortcuts" e1.img e2.img e3.img
KARGS="serial=0" ENVS="FRESH_MEMORY=0 UVM_VMM_PAGE_CHUNK= TRIM=0 UVM_VMM_DROP_CLASSES=" try "nothing changed" e1.img e2.img e3.img
KARGS="serial=3" try "messages" e1.img e2.img e3.img; tr -d '\r' < vm/serial.log | grep -aiE "virtio|msi|interrupt|pci|vector|disk" | cut -c1-200 | tail -30; cp vm/serial.log log/serial509.txt
