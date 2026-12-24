# Patch 0004 on the direct boot: get only the first part of memory ready before the boot goes on (uvm_early_mb), and don't clear
# tables in memory that is zero already (uvm_zero_ram). Three boots each, in turns; then one of each with messages, for the stages.
. ./kdkroot.txt; export KDKROOT WORK=$OUT/xnu-work; K="$GITHUB_WORKSPACE/vmm/kernel"
VMDIR=$OUT/best/vm "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
APPLE_CORECRYPTO=1 VARIANT=patched PATCHES=$(echo "$K"/patches/0001-*.patch "$K"/patches/0002-*.patch "$K"/patches/0004-*.patch) "$K/build-xnu.sh" kernel > kernel-mem.txt 2> log/xnu-build-mem.txt || { tail -30 log/xnu-build-mem.txt | cut -c1-300; exit 1; }
"$K/mkkc.sh" "$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-mem.txt)" "$K/sets/loaded.txt" kc/mem-loaded.kc > log/mkkc-mem.txt 2>&1 || { tail -20 log/mkkc-mem.txt | cut -c1-300; exit 1; }
. "$K/direct.sh"
try() {
  case $1 in
    memref) direct mem-loaded "memref-$2" ;;
    early) direct mem-loaded "early-$2" BOOT_ARGS="serial=0 uvm_early_mb=1024" ;;
    zero) direct mem-loaded "zero-$2" BOOT_ARGS="serial=0 uvm_zero_ram=1" ;;
    both) direct mem-loaded "both-$2" BOOT_ARGS="serial=0 uvm_early_mb=1024 uvm_zero_ram=1" ;;
    both512) direct mem-loaded "both512-$2" BOOT_ARGS="serial=0 uvm_early_mb=512 uvm_zero_ram=1" ;;
  esac
}
turns 3 memref early zero both both512
direct mem-loaded stages-1 BOOT_ARGS="serial=3"; direct mem-loaded stages-2 BOOT_ARGS="serial=3 uvm_early_mb=512 uvm_zero_ram=1"
uc exec -- /usr/bin/vm_stat; uc exec -- /usr/sbin/sysctl hw.memsize vm.pages vm.page_free_count vm.page_free_target
"$B/vm-down.sh"
