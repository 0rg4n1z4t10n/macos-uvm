# The direct boot with our kernel against the best firmware path (BHYVE-min, the firmware thread's OpenCore, Apple's kernel), both
# with recovery's library cache stored unpacked and serial=0, both with our process 1 and agent. Five boots each, taking turns.
main=$OUT K="$GITHUB_WORKSPACE/vmm/kernel" kc=serial-loaded
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
make -C "$GITHUB_WORKSPACE/vmm/hv" -j"$(sysctl -n hw.ncpu)" > "$main/make.log" 2>&1 || { grep -A3 error "$main/make.log" | head -40; exit 1; }
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -iE "error|warning"
[ -d "$main/bins" ] || perl -e 'alarm 90; exec @ARGV' git clone -q --depth 1 -b vmm-logs/bins-0e4031d39ef1-49c0777b81f8 "https://github.com/$GITHUB_REPOSITORY" "$main/bins" || exit 1
export LOGDIR=$main/log OUT=$main/best; mkdir -p "$OUT/vm" "$OUT/log"; cd "$OUT"; ln -f "$main/vm/BaseSystem.cdr" vm/BaseSystem.cdr
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
best=(BOOT_ARGS=serial=0 FW="$main/bins" OSXKVM="$main/bins/oc" FWNAME=BHYVE-min)
image dyld UNCOMPRESS=System/Library/dyld BOOT_ARGS=serial=0
[ -f rec-dyld.cdr ] || { cat vm/vm-up.out | tail -20; exit 1; }
"$B/vm-down.sh"; mkdir -p kc; "$K/kc.sh" get rec-dyld.cdr kc/image.kc; cat kc/boot-uuid
t() {
  case $1 in
    best) boot dyld "best-$2" "${best[@]}" ;;
    direct) cp "$main/kc/$kc.kc" vm/boot.kc; cp kc/boot-uuid vm/boot-uuid; boot dyld "direct-$2" KCBOOT=1 BOOT_ARGS=serial=0 ;;
  esac
  [ -s vm/ready.json ] || { echo "$1-$2 not ready: $(wc -c < vm/serial.log) bytes of serial output"; tail -5 vm/vmm.err; }
}
for i in 1 3 5; do t direct $i; t best $i; [ $i = 5 ] || { t best $((i + 1)); t direct $((i + 1)); }; done
"$B/vm-down.sh"
