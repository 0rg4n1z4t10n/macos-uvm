# Sourced by live scripts: boots of recovery with our process 1, agent and an unpacked library cache (image.sh), in $OUT/best.
# direct KC TAG [VAR=VALUE]...: our own start of collection kc/KC.kc, serial=0. firmware TAG ...: BHYVE-min, OpenCore, boot.efi.
# turns N NAME...: N rounds of the function try NAME ROUND, every round starting one name further, then the averages.
main=$OUT K=$GITHUB_WORKSPACE/vmm/kernel
export LOGDIR=$main/log OUT=$main/best; mkdir -p "$OUT/vm"; ln -sfn "$LOGDIR" "$OUT/log"; cd "$OUT" || exit 1
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
rows=$main/log/rows.txt
row() { "$@" 2>&1 | grep -v "Terminated\|sleep 0.0\|uvmctl.py\|^done" | tee -a "$rows"; [ -s vm/ready.json ] || { echo "not ready: $(wc -c < vm/serial.log) bytes of serial output"; tail -5 vm/vmm.err; }; }
direct() { local kc=$1 tag=$2; shift 2; "$B/vm-down.sh" > /dev/null 2>&1; cp "$main/kc/$kc.kc" vm/boot.kc && cp "$main/kc/boot-uuid" vm/boot-uuid && row boot dyld "$tag" KCBOOT=1 BOOT_ARGS=serial=0 "$@"; }
firmware() { local tag=$1; shift; row boot dyld "$tag" BOOT_ARGS=serial=0 FW="$main/bins" OSXKVM="$main/bins/oc" FWNAME=BHYVE-min "$@"; }
turns() {
  local n=$1 r i; shift; local names=("$@")
  for ((r = 0; r < n; r++)); do for ((i = 0; i < $#; i++)); do try "${names[(i + r) % $#]}" $((r + 1)); done; done
  python3 "$K/rows.py" "$rows" "$@"
}
