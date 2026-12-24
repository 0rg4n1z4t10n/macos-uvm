# On the direct boot with Apple's shipped collection and everything that 463 to 466 time: what is left to try in the boot arguments,
# and the APIC settings of the VMM. Three boots each, in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() {
  case $1 in
    refa) quick image "refa-$2" ;;
    delay3) quick image "delay3-$2" BOOT_ARGS="${quick/gb=1/gb=3}" ;;
    noign) quick image "noign-$2" BOOT_ARGS="$quick dyld_flags=0x8" ;;
    x2dl) quick image "x2dl-$2" VMM_FLAGS="-W -x" UVM_VMM_TSC_DEADLINE=1 ;;
  esac
}
turns 3 refa delay3 noign x2dl
"$B/vm-down.sh"
