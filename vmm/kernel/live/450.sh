# On the direct boot with Apple's kernel: how much memory and how many processors. Three boots each, in turns.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"
try() {
  case $1 in
    4g) direct apple-loaded "4g-$2" ;;
    3g) direct apple-loaded "3g-$2" MEM=3G ;;
    2g) direct apple-loaded "2g-$2" MEM=2G ;;
    cpu2) direct apple-loaded "cpu2-$2" CPUS=2 ;;
    cpu1) direct apple-loaded "cpu1-$2" CPUS=1 ;;
  esac
}
turns 3 4g 3g 2g cpu2 cpu1
"$B/vm-down.sh"
