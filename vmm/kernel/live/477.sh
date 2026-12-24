# On the direct boot with Apple's kernel: boot arguments, and the APIC settings of the VMM. Three boots each, in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() {
  case $1 in
    refa) direct apple-loaded "refa-$2" ;;
    delay3) direct apple-loaded "delay3-$2" BOOT_ARGS="serial=0 delay_above_gb=3" ;;
    nbuf) direct apple-loaded "nbuf-$2" BOOT_ARGS="serial=0 nbuf=1024" ;;
    noign) direct apple-loaded "noign-$2" BOOT_ARGS="serial=0 dyld_flags=0x8" ;;
    x2dl) direct apple-loaded "x2dl-$2" VMM_FLAGS="-W -x" UVM_VMM_TSC_DEADLINE=1 ;;
  esac
}
turns 3 refa delay3 nbuf noign x2dl
"$B/vm-down.sh"
