#now
# (stops 030, whose vsock client waited forever for an answer)
pkill -f cmd-030.sh; sudo pkill -f vsock.py; sleep 3
# Process 1 image with network and vsock; what loads without launchd; then timed variants, two boots each.
vmsh() { "$GITHUB_WORKSPACE/vmm/ci/vmsh.py" "$@"; }
T="$GITHUB_WORKSPACE/vmm/ci/trial.sh"
base=(PID1=1 FB=0 NET=1 VSOCK=1 VMM_FLAGS=-W)
echo "ROW tag                  fw kernel   pid1   init  shell (s from VMM start, host clock)"
"$T" pid1-net REBUILD=1 "${base[@]}"
vmsh -t 60 'ioreg -c AppleVirtIOPCITransport | grep -o "AppleVirtIO[A-Za-z]*" | sort | uniq -c; ifconfig -a | grep -E "^[a-z]|ether|inet "; ls /dev/cu.* 2>&1; kextstat 2>&1 | grep -v com.apple.kpi | wc -l; kmutil showloaded 2>&1 | grep -i -E "virtio|16x50|serial" | head'
for v in a b; do
  "$T" pid1-$v "${base[@]}"
  "$T" nowire-$v "${base[@]}" IGNORE_MSRS=0
  "$T" mem2g-$v "${base[@]}" MEM=2G
  "$T" serial1-$v "${base[@]}" BOOT_ARGS=serial=1
done
