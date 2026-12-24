# On the direct boot: which drivers, how much memory and how many processors. Three boots each, in turns.
K="$GITHUB_WORKSPACE/vmm/kernel"; . ./kdkroot.txt; export KDKROOT
"$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"; VMDIR=$OUT/best/vm "$GITHUB_WORKSPACE/vmm/ci/vm-down.sh"
for s in minimal lean; do
  python3 "$K/kcset.py" "$KDKROOT" "$K/sets/$s.txt" --out kc/$s.txt | tail -1; cat "$K/sets/extra.txt" >> kc/$s.txt; sort -u -o kc/$s.txt kc/$s.txt
  "$K/mkkc.sh" "$(sed -n 's/^KERNEL=\([^ ]*\).*/\1/p' kernel-serial.txt)" kc/$s.txt kc/serial-$s.kc > log/mkkc-$s.txt 2>&1 || grep -iE "error|could not|missing|not found|undefined" log/mkkc-$s.txt | head | cut -c1-300
done; ls -la kc/*.kc
. "$K/direct.sh"
try() {
  case $1 in
    refd) direct serial-loaded "refd-$2" ;;
    minimal|lean) direct "serial-$1" "$1-$2" ;;
    3g) direct serial-loaded "3g-$2" MEM=3G ;;
    2g) direct serial-loaded "2g-$2" MEM=2G ;;
    cpu2) direct serial-loaded "cpu2-$2" CPUS=2 ;;
    cpu1) direct serial-loaded "cpu1-$2" CPUS=1 ;;
  esac
}
turns 3 refd minimal lean 3g 2g cpu2 cpu1
"$B/vm-down.sh"
