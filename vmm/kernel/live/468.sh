# Drivers left out of Apple's shipped collection by its property lists alone, on top of everything else: the 79 that recovery loads
# (loaded), what sets/minimal.txt and sets/lean.txt name. A boot of each with messages, then round 1; rounds 2 and 3 are script 470.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
for s in loaded minimal lean; do
  drop $s; quick "drop-$s" "$s-log" BOOT_ARGS="${quick/=0/=3}"; grep -aiE "panic|can.t|fail" vm/serial.log | grep -v ACM | head -5 | cut -c1-160
done
round 1 all loaded minimal lean; "$B/vm-down.sh"
