cd "$OUT"; T=$GITHUB_WORKSPACE/recovery-xcode/tools
"$VMM/ci/get-basesystem.sh"; ls -la BaseSystem.cdr
( hdiutil create -quiet -size 10g -fs APFS -volname uvmdev -layout GPTSPUD -type UDIF work && echo "work disk at $SECONDS s"; ls -la work.dmg; du -m work.dmg ) &
CACHE=host ADD=$GITHUB_WORKSPACE/recovery-xcode/added.txt $T/mkroot.sh "$PWD/BaseSystem.cdr" "$PWD/root.raw" 2>&1
wait
v=$(mount | awk '/Volumes\/iOS_22F77/ {print $1}'); diskutil info "$v" | grep -E "Volume Name|Part of Whole|Used Space"
diskutil info "$v" | awk '/APFS Physical Store:/ {print $NF}'
$T/share.sh /System/Volumes/Data$(readlink -f /Applications/Xcode.app) /System/Volumes/Data/Library/Developer/CoreSimulator/Caches
