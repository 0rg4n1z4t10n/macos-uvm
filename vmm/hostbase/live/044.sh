# uvm build without hdiutil (vmm/hostbase/uvm/disks-without-hdiutil.patch): hostfs writes the disks and zeros a layer's free space. In half of the sessions the Mac went
# silent when a first build began, with hdiutil at work. Five first builds from: host here, each step with its time, then Apple's own tools look at the disks. No network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
unset NET; rm -rf uvm-src uvm-home; git init -q uvm-src; cd uvm-src
git fetch -q --depth 1 "https://github.com/$GITHUB_REPOSITORY" "$(sed -n "s/ disks-without-hdiutil.patch//p" "$H/uvm/onto")" && git checkout -q FETCH_HEAD && git apply "$H/uvm/disks-without-hdiutil.patch" || exit 1
W=$PWD B=$W/vmm/ci H=$W/vmm/hostbase; build || exit 1; cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c"; make -s -C "$H" || exit 1
( time swift build --product uvm ) 2>&1 | grep "error\|Build\|real" | tail -20; uvm=$PWD/.build/debug/uvm; [ -x "$uvm" ] || exit 1; cd ..
export UVM_VMM_CORE=$W/vmm/hv/build/uvm-vmm-core UVM_START=$B/uvm-start UVM_VMM_TREE=$W/vmm UVM_HOME=$PWD/uvm-home
uvm() { perl -e 'alarm 100; exec @ARGV' "$uvm" "$@"; }
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fi; }
rm -rf image-host; cp -R uvm-src/examples/recovery image-host; perl -pi -e 's/^from: recovery.*/from: host/' image-host/uvm.yaml
( while sleep 0.1; do pgrep -lf '^/usr/bin/hdiutil|diskimages-helper|diskimagesiod'; done > seen.txt ) & watcher=$!
for i in 1 2 3 4 5; do rm -rf uvm-home; echo "== first build $i, $(date +%T)"
  ( time uvm build -t local/disks image-host ) 2>&1 | grep -v "^user\|^sys\|^$" | perl -pe '$|=1; s/^/sprintf "%02d:%02d ", (localtime)[1,0]/e' | cut -c1-170 | { [ $i = 1 ] && cat || grep "rror\|real\|cleared\|anew"; }
  layer=$(find uvm-home -name uvmdata.img -path '*images*' | head -1); layer=${layer:-$(find uvm-home -name uvmdata.img | head -1)}
  check "first build $i, nothing deleted in $layer" '[ -s "$layer" ] && ! grep -aq "DELETED-MARKER" "$layer"'; sleep 1; done
kill $watcher; check "no hdiutil at work ($(sort -u seen.txt | head -3 | tr '\n' ' '))" '[ ! -s seen.txt ]'
for i in 1 2; do out=$(uvm run --rm --timing local/disks -- /bin/sh -c 'hello.sh 7; e=$?; mount | grep Volumes; cat /Volumes/uvmdata/built.txt; ls -la /Volumes/uvmdata; echo x > /Volumes/uvmwork/x && echo written; exit $e' 2>&1); st=$?; echo "$out" | tail -22; check "run $i ($st)" '[ $st = 7 ] && grep -q written <<< "$out"'; done
uvm push --dry-run local/disks 2>&1 | tail -8 | cut -c1-160
echo "== Apple's tools, now with hdiutil"
cp -c "$layer" layer.img; cp -c "$(find uvm-home -name 'uvmwork-*.img' | head -1)" work.img; hdiutil create -quiet -fs JHFS+ -volname theirs -size 64m -layout GPTSPUD -format UDTO -srcfolder image-host theirs && mv theirs.cdr theirs.img
for d in theirs layer work; do ls -ls $d.img; dev=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage $d.img | awk '/HFS/ {print $1}')
  fsck_hfs -fn "$dev" 2>&1 | tail -4; mkdir -p mnt-$d; sudo mount -t hfs -o nobrowse "$dev" mnt-$d && mount | grep mnt-$d; sudo sh -c "for i in 1 2 3 4 5 6 7 8 9; do echo \$i > mnt-$d/new\$i; done; ls -A mnt-$d | tr '\n' ' '"
  sudo umount mnt-$d; fsck_hfs -fn "$dev" 2>&1 | tail -1; check "fsck_hfs agrees with $d after writing" 'fsck_hfs -fn "$dev" > /dev/null 2>&1'; hdiutil detach "$dev" > /dev/null
  python3 -c "
import struct,sys
f=open('$d.img','rb'); f.seek(512+72); e,=struct.unpack('<Q',f.read(8)); f.seek(e*512+32); v=struct.unpack('<Q',f.read(8))[0]*512
f.seek(v+1024); h=f.read(512); b,=struct.unpack_from('>I',h,40); j,=struct.unpack_from('>I',h,12); f.seek(v+j*b); i=f.read(52); at,size=struct.unpack_from('>2Q',i,36); f.seek(v+at); print('journal', h[4:12].hex(), i[:4].hex(), size, struct.unpack('<IIQQQIIII',f.read(48)))"
done; rm -rf uvm-home uvm-src/.build
