# The direct boot with our kernel against the best firmware path with Apple's: same image, process 1 and agent, serial=0. Five boots
# each, taking turns. First one direct boot with messages, for the network's part.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
make -C "$GITHUB_WORKSPACE/vmm/guest" 2>&1 | grep -iE "error|warning"
"$B/vm-down.sh"; "$K/guestput.sh" "$OUT/rec-dyld.cdr" || exit 1
direct serial-loaded log-1 BOOT_ARGS=serial=3; grep -aE "net:|AMFI.*uvm|uvm-net" vm/serial.log | cut -c1-200 | tail -8
try() { case $1 in firmware) firmware "firmware-$2" ;; direct) direct serial-loaded "direct-$2" ;; esac; }
turns 5 direct firmware
"$B/vm-down.sh"
