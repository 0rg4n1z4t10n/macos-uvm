# A shared folder at any path, a writable /usr/local, and what they cost a start that doesn't need them.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
pkill -f uvm-vmm-core; none_runs; h=share/t; mkdir -p $h; unset VMM_CORE; w=/usr/local/uvm/uvm-init
g() { guest $k "$@" 2>&1; }
md5 -q base/disk.img > base.md5; ls -ls base/disk.img | cut -c1-80; grep -o '"disk": [0-9]*' base/image.json
begin ab; g "mount | head -3; df -k / | tail -1; mkdir /src; echo x > /usr/local/x;"
g "time $w writable /src; mount | head -1; df -k / | tail -1; time mount_virtiofs share /src; ls /src; echo root > /src/t/fromroot; time $w writable /deep/er/folder /usr/local; ls -ld /deep/er/folder"
ok "a folder in /" "$(cat share/t/fromroot)" root
g "echo hello > /usr/local/hello; mkdir -p /usr/local/Cellar/a; for i in \$(jot 300); do echo \$i > /usr/local/Cellar/a/\$i; done; dd if=/dev/zero of=/usr/local/big bs=1m count=300 2>&1 | tail -1; sync; cat /usr/local/hello; cat /usr/local/Cellar/a/* | md5; rm /usr/local/big; touch /.dockerenv; ls -a / | head -4 | tr '\n' ' '"
ls -ls vm-ab/disk.writes | cut -c1-60; tail -3 vm-ab/vmm.err | cut -c1-120
"$B/direct-boot.sh" --stop vm-ab > /dev/null 2>&1; none_runs; ok "the base is as it was" "$(md5 -q base/disk.img)" "$(cat base.md5)"
echo "=== the same VM again"; boot ab "$B/uvm-start" base/disk.img vm-ab | grep ROW; ok "still there" "$(g "cat /usr/local/hello; cat /usr/local/Cellar/a/* | wc -l | tr -d ' '; ls -d /src")" "hello
300
/src"; g "time $w writable /src2; mount | head -1"
pkill -9 -f uvm-vmm-core; none_runs; echo "=== stopped hard, and again"; boot ab "$B/uvm-start" base/disk.img vm-ab | grep ROW; g "cat /usr/local/hello; time $w writable /src3; ls -d /src*; mount | head -1; fsck_hfs -n /dev/rdisk0s1 | tail -2"
"$B/direct-boot.sh" --stop vm-ab > /dev/null 2>&1; none_runs
echo "=== a read-only layer"; hdiutil create -quiet -size 20m -fs HFS+ -volname lay -layout GPTSPUD -type UDIF lay.dmg && hdiutil attach -quiet lay.dmg && mkdir /Volumes/lay/dir && echo l > /Volumes/lay/dir/f && hdiutil detach -quiet /Volumes/lay && hdiutil convert -quiet lay.dmg -format UDTO -o lay && mv lay.cdr lay.img
k=ac; rm -rf vm-ac; DISKS=$PWD/lay.img:ro SHARES="share=$PWD/share" boot ac "$B/uvm-start" base/disk.img vm-ac | grep ROW
g "sleep 1; mount | grep lay; $w writable /Volumes/lay/src /Volumes/lay/dir/sub; ls /Volumes/lay /Volumes/lay/dir; cat /Volumes/lay/dir/f; mount_virtiofs share /Volumes/lay/src; ls /Volumes/lay/src; mount | grep lay"
"$B/direct-boot.sh" --stop vm-ac > /dev/null 2>&1; none_runs
echo "=== starts, with the free space and without"; true
for i in 1 2 3 4 5; do rm -rf vm-ad; boot ad "$B/uvm-start" base/disk.img vm-ad | grep ROW | cut -c1-40; "$B/direct-boot.sh" --stop vm-ad > /dev/null 2>&1; none_runs; done
