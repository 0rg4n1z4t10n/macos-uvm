#UVM-ORDERS puts Apple's updates, each on a disk of its own, on a system that is there: the first MB of a disk, run in the recovery of that system. The installer is the recovery's own.
exec > /dev/console 2>&1 < /dev/null
echo; echo UVM-ORDERS answers
export PATH=/usr/bin:/bin:/usr/sbin:/sbin COMMAND_LINE_INSTALL=1
say() { echo "UVM-UPDATE $*"; }
full='/Volumes/Macintosh HD'
i=0; until [ -d "$full/System/Library/CoreServices/Finder.app" ]; do i=$((i + 1)); [ $i -lt 90 ] || { mount; ls /Volumes; say failed: no system on a disk; exit 1; }; sleep 1; done
sleep 3
build() { sed -n '/ProductBuildVersion/{n;s/.*<string>\(.*\)<.*/\1/p;}' "$full/System/Library/CoreServices/SystemVersion.plist"; }
said=/private/var/tmp/uvm-said
put() { installer -verboseR -allowUntrusted -pkg "$1" -target "$full" 2>&1 | tee $said | awk '{ line = $0; sub(/[0-9.]+$/, "", line); if (line != last || ++n % 40 == 0) print "UVM-UPDATE " $0; last = line; fflush() }'; }
was=$(build); say "from $was"; mount | grep Volumes; df -m "$full"
for p in /Volumes/*/*.pkg; do
  [ -e "$p" ] || continue
  pkgutil --check-signature "$p" | head -20
  pkgutil --check-signature "$p" | grep -q 'Apple Root CA' || { say "failed: ${p##*/} is not signed by Apple"; exit 1; }
  say "package ${p##*/}"
  put "$p"
  # From 10.14 on Apple's packages refuse a disk that isn't APFS, and ours isn't; what is in them doesn't mind. So that question goes out of the package's list, and with it the parts for a real Mac's firmware and recovery.
  grep -q APFS $said || continue
  parts="$full/private/var/tmp/uvm-parts"
  say "the same without the question for APFS"
  pkgutil --expand "$p" "$parts" || { say "failed: the package can't be opened"; exit 1; }
  perl -0pi -e 's{<(?:volume|installation)-check\b[^>]*/>}{}g;
    s{<pkg-ref id="com\.apple\.pkg\.(?:EmbeddedOSFirmware|FirmwareUpdate|SecureBoot|macOSBrain|[^"]*RecoveryHDUpdate[^"]*)"(?:[^>]*/>|(?:[^>]*[^/>])?>.*?</pkg-ref>)}{}gs' "$parts/Distribution"
  grep -o '#[^<]*\.pkg' "$parts/Distribution"
  pkgutil --flatten "$parts" "$full/private/var/tmp/uvm-one.pkg" && rm -rf "/Volumes/Macintosh HD/private/var/tmp/uvm-parts" && put "$full/private/var/tmp/uvm-one.pkg"
  rm -f "/Volumes/Macintosh HD/private/var/tmp/uvm-one.pkg"
done
tail -60 /var/log/install.log | cut -c1-300
ls -l "$full" "$full/System/Library/PrelinkedKernels" "$full/private/var/db/dyld"; df -m "$full"; sync
now=$(build)
umount "$full" || diskutil unmount force "$full"
sync
if [ "$now" = "$was" ]; then say "failed: it is still $was"; else say "made $now"; fi
echo UVM-APPS end
exit 0
