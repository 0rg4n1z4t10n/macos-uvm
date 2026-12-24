# 015: the layer disk, and the chroot check of why Node was killed there.
cd "$OUT"; R=$GITHUB_WORKSPACE/runner/recovery
ls -la "$VMM/guest/build" 2>/dev/null | head -5
"$VMM/ci/get-basesystem.sh"; mkdir -p vm; cp -c BaseSystem.cdr vm/BaseSystem.cdr
"$R/layer.sh" "$OUT/layer" || exit 1
rm -rf datadir; mkdir datadir; ditto layer datadir; touch datadir/uvm-session
"$R/mkdisk.sh" "$OUT/datadir" "$OUT/data.cdr" uvmdata 4g || exit 1
echo "== chroot"
cp -c BaseSystem.cdr chroot.cdr
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage chroot.cdr | awk 'NR==1 {print $1}')
cont=$(diskutil info "$(diskutil list "$disk" | awk '/Apple_APFS/ {print $NF; exit}')" | awk '/APFS Container:/ {print $NF}')
vol=$(diskutil list "$cont" | awk '/Base System/ {print $NF; exit}')
d=/tmp/uvm-rr; mkdir -p "$d"; sudo mount -t apfs -o nobrowse,owners "/dev/$vol" "$d" || exit 1
sudo ditto "$d/System/Library/Templates/Data" "$d/System/Volumes/Data"
sudo mount -t devfs devfs "$d/dev"
ldisk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage data.cdr | awk '/Apple_HFS/ {print $1; exit}')
sudo mkdir -p "$d/Volumes/uvmdata"; sudo mount -t hfs "$ldisk" "$d/Volumes/uvmdata" || exit 1
node='n=$(ls /Volumes/uvmdata/actions-runner/externals/node*/bin/node | head -1); $n -e "console.log(\"node\", process.version)"; echo "rc=$?"'
echo "-- node in the chroot"; sudo chroot "$d" /bin/bash -c "$node" 2>&1 | tail -2
echo "-- node in the chroot, with the same path valid outside it (amfid checks by path)"
sudo ln -sfn "$d/Volumes/uvmdata" /Volumes/uvmdata
sudo chroot "$d" /bin/bash -c "$node" 2>&1 | tail -2
sudo rm -f /Volumes/uvmdata
echo "-- runner signature after layer.sh"; codesign -dv layer/actions-runner/bin/Runner.Listener 2>&1 | grep -E "Signature|TeamIdentifier"
for m in "$d/Volumes/uvmdata" "$d/dev" "$d"; do sudo umount "$m" 2>/dev/null || sudo diskutil unmount force "$m" > /dev/null; done
hdiutil detach -force "$disk" > /dev/null; hdiutil detach -force "$ldisk" > /dev/null 2>&1; rm -f chroot.cdr
echo "015 done"
