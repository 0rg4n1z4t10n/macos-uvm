# 1) The disk fix: the base and eight more disks in one start, counted in the guest (slots 9 and higher had no interrupt route).
# 2) The fill while the guest is idle, as a runner waiting for its job: 60 s after the first command, how far it got, the VMM's
#    resident memory, and 512 MB used then, against the same without the fill.
# 3) hvbench par last: its vCPU threads now end their processors first (082 lost its Mac there twice).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
cd "$OUT"; build || exit 1
cc -O2 -Wall -Wextra -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c" || exit 1
cc -O2 -mmacosx-version-min=11.0 -o memnow "$W/vmm/guest/memnow.c" || exit 1
cc -O2 -o hvbench "$W/vmm/tools/hvbench.c" -framework Hypervisor && codesign -f -s - --entitlements "$W/vmm/tools/hv.entitlements" hvbench
guard
"$B/get-basesystem.sh"
"$B/mkbase.sh" base > mkbase.log 2>&1; grep -a "made in" mkbase.log | cut -c1-80
export NETKEY=$KEY NET=1
rss() { ps -axo rss=,comm= | awk '/uvm-vmm-core$/ {s += $1} END {printf "%d MB", s / 1024}'; }
for i in 1 2 3 4 5 6 7 8; do mkfile -n 64m "extra$i.img"; done
DISKS="extra1.img extra2.img:ro extra3.img extra4.img extra5.img extra6.img extra7.img extra8.img" boot disks "$B/uvm-start" base/disk.img vm-disks
guest disks "ls /dev | grep -c '^disk[0-9]*\$'; ioreg -r -c AppleVirtIOBlockStorageDevice | grep -c 'AppleVirtIOBlockStorageDevice.*, registered'; ioreg -r -c AppleVirtIOBlockStorageDevice | grep -c '!registered'" 2> /dev/null |
  tr '\n' ' ' | sed 's/^/DISKS whole disks, registered, unregistered (want 9 9 0): /' | tee -a log/rows.txt; echo
cp vm-disks/vmm.err log/vmm-disks.txt; down disks
idle() {
  local k=$1 uc=(sudo python3 "$B/uvmctl.py" --vsock "vm-$1")
  guard
  UVM_VMM_FILL=$2 boot "$k" "$B/uvm-start" base/disk.img "vm-$k"
  [ -s "vm-$k/ready.json" ] || return
  echo "RSS $k after the first command: $(rss)" | tee -a log/rows.txt
  sleep 60
  echo "RSS $k 60 s later: $(rss); $(grep -a 'uvm-vmm: fill' "vm-$k/vmm.err" | tail -1)" | tee -a log/rows.txt
  "${uc[@]}" put -m 755 memnow /tmp/memnow
  "${uc[@]}" exec --timeout 200 -- /tmp/memnow 512 2> /dev/null | grep "^use" | sed "s/^/MEM $k /" | tee -a log/rows.txt
  echo "RSS $k after 512 MB: $(rss)" | tee -a log/rows.txt
  cp "vm-$k/vmm.err" "log/vmm-$k.txt"; down "$k"
}
idle idle-fill up
idle idle-off ""
guard
./hvbench -m 256 -t 60 par | tee log/par.txt
