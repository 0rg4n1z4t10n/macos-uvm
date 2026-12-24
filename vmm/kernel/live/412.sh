# The direct boot with our kernel against the best firmware path with Apple's: same image, process 1 and agent, serial=0. Five boots each, in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
cat "$main/kc/boot-uuid"
try() { case $1 in firmware) firmware "firmware-$2" ;; direct) direct serial-loaded "direct-$2" ;; esac; }
turns 5 direct firmware
"$B/vm-down.sh"
