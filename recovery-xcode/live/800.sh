# Release 0.0.10's VMM with the two patches, recovery's files, the disks as maps, and a work disk with the test app but no iPhone (804 makes its own).
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
git -C "$VMM/.." log --oneline -1 | cut -c1-90
grep -q EXIT_FOR_LAUNCHD_ANEW "$VMM/guest/uvm.h" || { git -C "$VMM/.." apply "$X/library-layer.patch" "$VMM/kboot/131.patch" || exit 1; }
make -C "$VMM/hv" -j4 > make.log 2>&1 || { tail make.log; exit 1; }
make -s -C "$VMM/guest" > guest.log 2>&1 || { tail guest.log; exit 1; }; make -s -C "$VMM/hostbase"
"$T/recovery.sh"; "$T/mkmap.sh" plain
DEMAND=1 "$T/mkmap.sh" all cache jobs files | cut -c1-200
x=$(readlink -f /Applications/Xcode.app)/Contents/Developer; find "$x"/{Toolchains,Platforms/{iPhoneOS,iPhoneSimulator,MacOSX}.platform} -type d -print0 | xargs -0 -n 40 -P 32 ls -ln > /dev/null
[ -d "$(. "$T/spec.sh"; ios_cache_folder)" ] || { t=$SECONDS; xcrun simctl runtime dyld_shared_cache update --all; echo "iOS's library cache made in $((SECONDS - t)) s"; }
"$T/mkmap.sh" xcode xcode | cut -c1-200; "$T/runtimedisk.sh"
hdiutil create -quiet -size 12g -fs APFS -volname uvmdev -layout GPTSPUD -type UDIF fresh; mkdir -p m; d=$(hdiutil attach -nobrowse -owners on -mountpoint "$PWD/m" fresh.dmg | awk 'NR==1 {print $1}')
sudo mkdir -p m/tmp m/work; sudo touch m/.uvm-work; sudo ditto "$X/app" m/app; sudo chown -R 0:0 m; hdiutil detach "$d" > /dev/null || hdiutil detach -force "$d"; ls -l fresh.dmg
