# The VMM's helpers, recovery's files, and the three disks as maps of this Mac's files.
. "$GITHUB_WORKSPACE/recovery-xcode/tools/lib.sh"
time make -s -C "$VMM/guest" > guest.log 2>&1 || tail guest.log; make -s -C "$VMM/hostbase"
time "$T/recovery.sh"
"$T/mkmap.sh" plain
"$T/mkmap.sh" cache cache
DEMAND=1 "$T/mkmap.sh" all cache jobs files; cp all.jobs/jobs.txt log/
x=$(readlink -f /Applications/Xcode.app)/Contents/Developer; time find "$x"/{Toolchains,Platforms/{iPhoneOS,iPhoneSimulator,MacOSX}.platform} -type d -print0 | xargs -0 -n 40 -P 32 ls -ln > /dev/null
"$T/mkmap.sh" xcode xcode; DEMAND=1 "$T/mkmap.sh" one cache jobs files xcode; ls -la */disk.map; df -m / | tail -1
