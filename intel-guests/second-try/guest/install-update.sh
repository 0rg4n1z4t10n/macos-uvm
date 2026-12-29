#UVM-UPDATE The first MB of a disk; the recovery's agent runs it. Apple's own installer in the recovery puts Apple's update packages, which lie on disks of their own, on a system that is there.
export PATH=/usr/bin:/bin:/usr/sbin:/sbin COMMAND_LINE_INSTALL=1
full='/Volumes/Macintosh HD'
i=0; until [ -d "$full/System/Library/CoreServices/Finder.app" ]; do i=$((i + 1)); [ $i -lt 90 ] || { mount; ls /Volumes; echo UVM-UPDATE failed; exit 1; }; sleep 1; done
sleep 3
version() { sed -n '/ProductBuildVersion/{n;s/.*<string>\(.*\)<.*/\1/p;}' "$full/System/Library/CoreServices/SystemVersion.plist"; }
echo "UVM-UPDATE from $(version)"; mount | grep Volumes; df -m "$full"
for p in /Volumes/*/*.pkg; do
  [ -e "$p" ] || continue
  echo "UVM-UPDATE package ${p##*/}"
  installer -verboseR -allowUntrusted -pkg "$p" -target "$full" 2>&1 | awk '{ line = $0; sub(/[0-9.]+$/, "", line); if (line != last || ++n % 40 == 0) print; last = line; fflush() }'
done
tail -60 /var/log/install.log | cut -c1-300
echo "UVM-UPDATE to $(version)"
ls -l "$full/System/Library/PrelinkedKernels/prelinkedkernel" "$full/private/var/db/dyld" "$full/System/Library/Caches/com.apple.kext.caches/Startup" 2>/dev/null; ls "$full"
df -m "$full"; sync
umount "$full" || diskutil unmount force "$full"
sync; echo UVM-UPDATE made
