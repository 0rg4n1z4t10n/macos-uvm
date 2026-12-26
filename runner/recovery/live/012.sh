# 012: layer disk (with gzip, shasum, du and a sudo stand-in), made with
# mkdisk.sh, then start the runner in a Recovery chroot.
cd "$OUT"; R=$GITHUB_WORKSPACE/runner/recovery
"$VMM/ci/get-basesystem.sh"
"$R/layer.sh" "$OUT/layer" || exit 1
rm -rf datadir; mkdir datadir; ditto layer datadir; touch datadir/uvm-session
time "$R/mkdisk.sh" "$OUT/datadir" "$OUT/data.cdr" uvmdata 4g || exit 1
echo "== chroot: Recovery's files with this Mac's kernel and services"
cp -c BaseSystem.cdr chroot.cdr
disk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage chroot.cdr | awk 'NR==1 {print $1}')
cont=$(diskutil info "$(diskutil list "$disk" | awk '/Apple_APFS/ {print $NF; exit}')" | awk '/APFS Container:/ {print $NF}')
vol=$(diskutil list "$cont" | awk '/Base System/ {print $NF; exit}')
d=/tmp/uvm-rr; mkdir -p "$d"; sudo mount -t apfs -o nobrowse,owners "/dev/$vol" "$d" || exit 1
sudo ditto "$d/System/Library/Templates/Data" "$d/System/Volumes/Data"
sudo mount -t devfs devfs "$d/dev"
ldisk=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage data.cdr | awk '/Apple_HFS/ {print $1; exit}')
sudo mkdir -p "$d/Volumes/uvmdata"; sudo mount -t hfs "$ldisk" "$d/Volumes/uvmdata" || exit 1
cat > chk.sh <<'C'
. /Volumes/uvmdata/runner-env.sh; cd /Volumes/uvmdata/actions-runner
echo "-- id: $(id)"
echo "-- Runner.Listener --version"; ./bin/Runner.Listener --version; echo "rc=$?"
for n in externals/node*/bin/node; do echo "-- $n"; $n -e 'console.log(process.version, process.arch, require("tls").rootCertificates.length + " root certs")'; echo "rc=$?"; done
echo "-- git"; git --version; git init -q /Volumes/uvmdata/tmp/gt && echo "git init ok"
echo "-- tools"; for t in gzip shasum du zip sudo tar; do printf '%s: ' $t; command -v $t; done
echo hello | gzip | gzip -d; echo hello | shasum -a 256; sudo -E echo "sudo stand-in ok"
echo "-- runner signatures"; codesign -dv bin/Runner.Listener 2>&1 | grep -E "Signature|TeamIdentifier"
n=$(ls externals/node*/bin/node | head -1)
echo "-- node, jitless"; $n --jitless -e 'console.log("jitless ok", process.version)'; echo "rc=$?"
echo "-- node signature"; codesign -dv "$n" 2>&1 | grep -E "flags|Authority|TeamIdentifier" | head -4
echo "-- config.sh --help"; ./config.sh --help 2>&1 | head -5; echo "rc=$?"
C
sudo cp chk.sh "$d/Volumes/uvmdata/chk.sh"
sudo chroot "$d" /bin/bash /Volumes/uvmdata/chk.sh 2>&1 | cut -c1-200
echo "-- node again, with the same path also valid outside the chroot (amfid checks signatures by path)"
sudo ln -sfn "$d/Volumes/uvmdata" /Volumes/uvmdata
sudo chroot "$d" /bin/bash -c '. /Volumes/uvmdata/runner-env.sh; n=$(ls /Volumes/uvmdata/actions-runner/externals/node*/bin/node | head -1); $n -e "console.log(\"node\", process.version)"; echo "rc=$?"'
sudo rm -f /Volumes/uvmdata
sudo rm -f "$d/Volumes/uvmdata/chk.sh"; sudo rm -rf "$d/Volumes/uvmdata/tmp/gt"
sudo pkill -f /Volumes/uvmdata/ 2>/dev/null; sleep 2
for m in "$d/Volumes/uvmdata" "$d/dev" "$d"; do sudo umount "$m" 2>/dev/null || sudo diskutil unmount force "$m" > /dev/null; done
hdiutil detach -force "$disk" > /dev/null; hdiutil detach -force "$ldisk" > /dev/null 2>&1
rm -f chroot.cdr
echo "012 done"
