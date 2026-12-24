# Drivers left out of Apple's shipped collection by its property lists alone (kcdrop.py), on the direct boot with everything that 463 to 466
# time: the 79 that recovery loads (loaded), what sets/minimal.txt and sets/lean.txt name. Five rounds over scripts 467, 468 and 470, first a boot of each with messages.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() { case $1 in all) quick image "alldrivers-$2" ;; *) quick "drop-$1" "$1-$2" ;; esac; }
for s in loaded minimal lean; do
  cat "$K/sets/$s.txt" "$K/sets/extra.txt" > "$main/kc/keep.txt"; python3 "$K/kcdrop.py" "$main/kc/image.kc" "$main/kc/drop-$s.kc" --keep "$main/kc/keep.txt"
  quick "drop-$s" "$s-log" BOOT_ARGS="${quick/=0/=3}"; grep -aiE "panic|can.t|fail" vm/serial.log | grep -v ACM | head -5 | cut -c1-160
done
round 1 all loaded minimal lean; "$B/vm-down.sh"
