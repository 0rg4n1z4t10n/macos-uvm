# The smaller library cache again: a start with the kernel's messages, as VMs with it gave no sign of life (707).
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
down > /dev/null 2>&1; "$T/usedlibs.sh" static "$OUT/static" > slim.txt 2>&1 || { tail slim.txt; exit 1; }
CACHE_DIR=$(find "$OUT/static" -type d -name dyld | head -1) DEMAND=1 "$T/mkmap.sh" slim cache jobs files 2>&1 | tail -2 | cut -c1-300
export BOOT_ARGS="serial=3 delay_above_gb=1 nbuf=2048 max_valid_dma_addr=512 -v" LIMIT=60 MEM=4G
once slim && g "mount | head -3"
sudo cat vm/serial.log > log/763-serial.log; tail -c 5000 log/763-serial.log | cut -c1-220; sudo grep -v "bad offset\|msr" vm/vmm.err | tail -5; down
