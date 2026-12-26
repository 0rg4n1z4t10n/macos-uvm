# 045's stop didn't reach the root-owned VMM (fixed: sudo pkill -QUIT); power it off, then Apple's image.
cd "$OUT"
D="$GITHUB_WORKSPACE/vmm/ci/direct-boot.sh"
"$D" --stop dvm1; pgrep -l uvm-vmm-core || echo "no VM running"
BOOT_ARGS="serial=3 -v" "$D" apple.dmg dvm2
sleep 75
grep -anE "Darwin Kernel|BSD root|launchd|Copyright|panic|IOPlatformUUID" dvm2/serial.log | head -12; tail -c 1500 dvm2/serial.log
"$D" --stop dvm2; pgrep -l uvm-vmm-core || echo "no VM running"
cp dvm2/serial.log "${LOGDIR:-log}/serial-direct-apple.log"
