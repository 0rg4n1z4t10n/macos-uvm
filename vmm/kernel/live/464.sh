# Round 2 of script 463's comparison.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
late="serial=0 delay_above_gb=1 max_valid_dma_addr=512 nbuf=1024"
try() {
  case $1 in
    plain) direct image "plain-$2" ;;
    args) direct image "args-$2" BOOT_ARGS="$late" ;;
    byte) direct image "byte-$2" UVM_VMM_FRESH_MEMORY=1 ;;
    keep) direct image "keep-$2" BOOT_ARGS="serial=0 keepsyms=1" ;;
    all) direct image "all-$2" BOOT_ARGS="$late keepsyms=1" UVM_VMM_FRESH_MEMORY=1 ;;
    later) direct image "later-$2" BOOT_ARGS="$late keepsyms=1" UVM_VMM_FRESH_MEMORY=1 UVM_VMM_PAGES_LATER=5000 ;;
  esac
}
python3 - "$main/kc/image.kc" <<'PY'
import struct, sys
kc = open(sys.argv[1], "rb").read(1 << 20)
at = 32
for _ in range(struct.unpack_from("<I", kc, 16)[0]):
    cmd, size = struct.unpack_from("<2I", kc, at)
    if cmd == 0x19:
        print("%-16s vm %#x, %.1f MB" % (kc[at + 8:at + 24].rstrip(b"\0").decode(), *(lambda v, n: (v, n / 1048576))(*struct.unpack_from("<2Q", kc, at + 24))))
    at += size
PY
# later: as all, but the page structs that are left are set up 5 s after process 1 starts instead of beside it.
direct image later-log BOOT_ARGS="serial=3 delay_above_gb=1 max_valid_dma_addr=512 nbuf=1024 keepsyms=1" UVM_VMM_FRESH_MEMORY=1 UVM_VMM_PAGES_LATER=5000; grep -a "kcboot: " vm/vmm.err; grep -a panic vm/serial.log
round 2 plain args byte keep all later
"$B/vm-down.sh"
