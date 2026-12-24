# On the direct boot with Apple's shipped collection and everything that 463 to 466 time (vmm/kernel/GAINS.md):
# how much memory and how many processors. Three boots each, in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
try() {
  case $1 in
    4g) best image "4g-$2" ;;
    3g) best image "3g-$2" MEM=3G ;;
    2g) best image "2g-$2" MEM=2G ;;
    cpu2) best image "cpu2-$2" CPUS=2 ;;
    cpu1) best image "cpu1-$2" CPUS=1 BOOT_ARGS=serial=0 ;;
  esac
}
turns 3 4g 3g 2g cpu2 cpu1
"$B/vm-down.sh"
