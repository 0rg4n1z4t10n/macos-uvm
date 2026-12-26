# The system disk of a VM on the Mac's own files made writable, and folders in / there.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; mkdir -p two; w=/usr/local/uvm/uvm-init
g() { guest $k "$@" 2>&1; }
live() { "$W/vmm/hostbase/hostbase.sh" live "$VMDIR"; }
touch "$W/vmm/hostbase/build/no-sums"; VMM_CORE=/usr/bin/true VMDIR=vm-map live > hb.log 2>&1; m=$(ls -d "$HOME"/Library/Caches/macos-uvm/host/*/disk.map | head -1); [ -f "$m" ] || { tail -5 hb.log; exit 1; }
ls -ls "$m" | cut -c1-60; md5 -q "$m" > hb.md5
for i in 1 2; do k=hb; SHARES="two=$PWD/two" UVM_VMM_CACHE_LATER=1 boot $k live | grep ROW | cut -c1-40
  g "ls /src 2> /dev/null; time $w writable /usr/local; time $w share two /src$i; mount | head -1; echo host > /src$i/host$i; echo $i >> /usr/local/list; cat /usr/local/list; df -k / | tail -1"; ok "a folder in /" "$(cat two/host$i)" host
  "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; done
ok "the map is as it was" "$(md5 -q "$m")" "$(cat hb.md5)"; tail -2 vm-hb/vmm.err | cut -c1-150
