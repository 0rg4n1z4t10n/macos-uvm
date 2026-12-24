# On the direct boot with Apple's shipped collection and everything that 463 to 466 time. Process 1 takes a second longer from exec to
# main with the memory arguments (3.1 s against 2.0): which of them costs that? nonbuf: without nbuf=1024; nodelay: without the later page
# structs. x2dl: the VMM's x2APIC with TSC deadlines. slots: 4 command slots per disk instead of 32. Three boots each, in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() {
  case $1 in
    refa) quick image "refa-$2" ;;
    nonbuf) quick image "nonbuf-$2" BOOT_ARGS="${quick/ nbuf=1024/}" ;;
    nodelay) quick image "nodelay-$2" BOOT_ARGS="serial=0 nbuf=1024 keepsyms=1" ;;
    x2dl) quick image "x2dl-$2" VMM_FLAGS="-W -x" UVM_VMM_TSC_DEADLINE=1 ;;
    slots) quick image "slots-$2" UVM_VMM_AHCI_SLOTS=4 ;;
  esac
}
turns 3 refa nonbuf nodelay slots x2dl
"$B/vm-down.sh"
