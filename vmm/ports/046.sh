# 045 on a volume of less than 10 GB, and a folder below one of a read-only layer.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; mkdir -p two; w=/usr/local/uvm/uvm-init; rm -f two/*
g() { guest $k "$@" 2>&1; }
for i in 1 2 3 4; do k=ag$i; rm -rf vm-$k; SHARES="two=$PWD/two" boot $k "$B/uvm-start" base/disk.img vm-$k | grep ROW | cut -c1-40
  g "time $w dummy 2> /dev/null; time $w writable /src; time mount_virtiofs two /src; echo root > /src/from$i" | grep real; ok "a folder in /" "$(cat two/from$i)" root
  [ $i = 1 ] && { echo first > two/c; g "cat /src/c" > /dev/null; echo changed > two/c; ok "changed" "$(g "cat /src/c; ls /src | wc -l | tr -d ' '")" "changed
2"; g "sync; time $w writable /src; time $w writable /other" | grep real; }
  ls -ls vm-$k/disk.writes | cut -c1-12; "$B/direct-boot.sh" --stop vm-$k > /dev/null 2>&1; none_runs; done
echo "=== a read-only layer"; k=ah; rm -rf vm-ah; DISKS=$PWD/lay.img:ro SHARES="two=$PWD/two" boot ah "$B/uvm-start" base/disk.img vm-ah | grep ROW | cut -c1-40; md5 -q lay.img
g "sleep 1; mount | grep lay; mkdir /Volumes/lay/x; time $w writable /Volumes/lay/src /Volumes/lay/dir/sub; ls /Volumes/lay /Volumes/lay/dir; cat /Volumes/lay/dir/f; time $w writable /Volumes/lay/dir/sub/sub2; ls /Volumes/lay/dir/sub; mount_virtiofs two /Volumes/lay/src; ls /Volumes/lay/src; echo w > /Volumes/lay/dir/f; mount | grep lay"; md5 -q lay.img
"$B/direct-boot.sh" --stop vm-ah > /dev/null 2>&1; none_runs
