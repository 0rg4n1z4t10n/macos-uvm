# Drivers left out of Apple's shipped collection by its property lists alone (kcdrop.py), on the direct boot with everything that 463 to 466
# time: the 79 that recovery loads (loaded), what sets/minimal.txt and sets/lean.txt name, and
# fix: the kexts' chained pointers done by kcboot (UVM_VMM_FIXUPS) with all drivers; now: the rest of the pages freed at once. Five rounds over scripts 467, 468 and 470, first a boot of each with messages.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
make -C "$GITHUB_WORKSPACE/vmm/hv" -j"$(sysctl -n hw.ncpu)" > "$main/make.log" 2>&1 || { grep -A3 error "$main/make.log" | head -40; exit 1; }
try() { case $1 in all) quick image "alldrivers-$2" ;; fix) quick image "fix-$2" UVM_VMM_FIXUPS=1 ;; now) quick image "now-$2" UVM_VMM_PAGES_LATER=0 ;; *) quick "drop-$1" "$1-$2" ;; esac; }
quick image fix-log BOOT_ARGS="${quick/=0/=3}" UVM_VMM_FIXUPS=1; grep -a "kcboot: " vm/vmm.err; grep -a panic vm/serial.log | head -3
for s in loaded minimal lean; do
  cat "$K/sets/$s.txt" "$K/sets/extra.txt" > "$main/kc/keep.txt"; python3 "$K/kcdrop.py" "$main/kc/image.kc" "$main/kc/drop-$s.kc" --keep "$main/kc/keep.txt"
  quick "drop-$s" "$s-log" BOOT_ARGS="${quick/=0/=3}"; grep -aiE "panic|can.t|fail" vm/serial.log | grep -v ACM | head -5 | cut -c1-160
done
round 1 all now fix loaded minimal lean; "$B/vm-down.sh"
