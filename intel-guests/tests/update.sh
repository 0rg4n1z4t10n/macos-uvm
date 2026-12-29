#UVM-ORDERS puts Apple's updates, each on a disk of its own, on a system that is there: the first MB of a disk, run in the recovery of that system. The installer is the recovery's own.
exec > /dev/console 2>&1 < /dev/null
echo; echo UVM-ORDERS answers
export PATH=/usr/bin:/bin:/usr/sbin:/sbin COMMAND_LINE_INSTALL=1
say() { echo "UVM-UPDATE $*"; }
full='/Volumes/Macintosh HD'
i=0; until [ -d "$full/System/Library/CoreServices/Finder.app" ]; do i=$((i + 1)); [ $i -lt 90 ] || { mount; ls /Volumes; say failed: no system on a disk; exit 1; }; sleep 1; done
sleep 3
build() { sed -n '/ProductBuildVersion/{n;s/.*<string>\(.*\)<.*/\1/p;}' "$full/System/Library/CoreServices/SystemVersion.plist"; }
was=$(build); say "from $was"; mount | grep Volumes; df -m "$full"
for p in /Volumes/*/*.pkg; do
  [ -e "$p" ] || continue
  pkgutil --check-signature "$p" | head -20
  pkgutil --check-signature "$p" | grep -q 'Apple Root CA' || { say "failed: ${p##*/} is not signed by Apple"; exit 1; }
  say "package ${p##*/}"
  installer -verboseR -allowUntrusted -pkg "$p" -target "$full" 2>&1 | awk '{ line = $0; sub(/[0-9.]+$/, "", line); if (line != last || ++n % 40 == 0) print "UVM-UPDATE " $0; last = line; fflush() }'
done
tail -60 /var/log/install.log | cut -c1-300
ls -l "$full" "$full/System/Library/PrelinkedKernels" "$full/private/var/db/dyld"; df -m "$full"; sync
now=$(build)
umount "$full" || diskutil unmount force "$full"
sync
if [ "$now" = "$was" ]; then say "failed: it is still $was"; else say "made $now"; fi
echo UVM-APPS end
exit 0
