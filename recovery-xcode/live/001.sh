sw_vers; uname -v; sysctl hw.memsize hw.ncpu machdep.cpu.brand_string; csrutil status; df -h / /System/Volumes/Data; vm_stat | head -5
echo "== xcodes"; ls -ld /Applications/Xcode*; sudo du -sh "$(readlink -f /Applications/Xcode.app)"; du -sh "$(readlink -f /Applications/Xcode.app)"/Contents/Developer/Platforms/* "$(readlink -f /Applications/Xcode.app)"/Contents/{SharedFrameworks,Frameworks,PlugIns,Applications,OTAPrivateFrameworks,Developer/Toolchains,Developer/usr,Developer/Library} 2>/dev/null
xcode-select -p; ls -la /Library/Preferences/com.apple.dt.Xcode.plist; plutil -p /Library/Preferences/com.apple.dt.Xcode.plist
echo "== runtimes"; xcrun simctl runtime list -v; xcrun simctl list runtimes
ls -la /Library/Developer /Library/Developer/* /Library/Developer/CoreSimulator/* 2>/dev/null | head -80
sudo du -sh /Library/Developer/* /Library/Developer/CoreSimulator/* /Library/Developer/CoreSimulator/Caches/dyld/* /Library/Developer/CoreSimulator/Volumes/* 2>/dev/null
mount | grep -i simul
echo "== host dyld"; ls -la /System/Library/dyld /System/Cryptexes/ /System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld 2>&1
echo "== launchd jobs of the host that name simulators or tests"; ls /Library/LaunchDaemons /Library/LaunchAgents; grep -lE "imulator|testmanager|DTS|dt\." /System/Library/LaunchDaemons/* /System/Library/LaunchAgents/* 2>/dev/null
launchctl print system | grep -iE "simul|testman|dt\." | head
echo "== recovery"; "$VMM/ci/get-basesystem.sh"; hdiutil imageinfo BaseSystem.cdr | grep -iE "partition|class|Total" | head -20
hdiutil attach -nobrowse -readonly -noverify -owners on -imagekey diskimage-class=CRawDiskImage -mountpoint /tmp/rec BaseSystem.cdr; diskutil apfs list | tail -40
cat /tmp/rec/System/Library/CoreServices/SystemVersion.plist | grep -A1 Version
cat /tmp/rec/private/etc/rc.cdrom /tmp/rec/etc/rc.cdrom 2>/dev/null | head -80; ls /tmp/rec/System/Library/Templates/Data /tmp/rec/System/Library/Templates/Data/*
find /tmp/rec -name 'rc.*' 2>/dev/null
echo "== tools in recovery"; ls /tmp/rec/bin /tmp/rec/usr/bin /tmp/rec/sbin /tmp/rec/usr/sbin /tmp/rec/usr/libexec | tr '\n' ' '
echo; echo "== kexts"; cat /tmp/rec/System/Library/KernelCollections/*.bundles 2>/dev/null | head -100; ls /tmp/rec/System/Library/Extensions
