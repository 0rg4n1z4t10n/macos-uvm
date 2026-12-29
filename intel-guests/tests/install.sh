#UVM-ORDERS puts all of 10.14 or 10.15 on an empty disk, as a Mac has it: APFS, laid out and filled by Apple's own installer, in the recovery of that release. The first MB of a disk; system-out.sh follows it there.
exec > /dev/console 2>&1 < /dev/null
echo; echo UVM-ORDERS answers
export PATH=/usr/bin:/bin:/usr/sbin:/sbin COMMAND_LINE_INSTALL=1 CM_BUILD=CM_BUILD
orders=$1
say() { echo "UVM-INSTALL $*"; }
full='/Volumes/Macintosh HD'
new=; for d in 0 1 2 3 4 5 6 7 8 9; do [ "$(dd if=/dev/rdisk$d bs=512 count=1 2> /dev/null | head -c 9)" != UVM-BLANK ] || new=$d; done
[ -n "$new" ] && diskutil partitionDisk disk$new 1 GPT APFS 'Macintosh HD' R || { diskutil list; say failed: no empty disk; exit 1; }
i=0; until set -- /Volumes/*/Packages/OSInstall.mpkg; [ -e "$1" ] && [ -d "$full" ]; do i=$((i + 1)); [ $i -lt 90 ] || { mount; ls /Volumes; say "failed: no installer of Apple's on a disk"; exit 1; }; sleep 1; done
pkgutil --check-signature "$1" | head -20
pkgutil --check-signature "$1" | grep -q 'Apple Root CA' || { say "failed: ${1##*/} is not signed by Apple"; exit 1; }
diskutil list disk$new; mount | grep Volumes
say "begins, ${1%/Packages/*}"
installer -verboseR -allowUntrusted -pkg "$1" -target "$full" 2>&1 | awk '{ line = $0; sub(/[0-9.]+$/, "", line); if (line != last || ++n % 40 == 0) print "UVM-INSTALL " $0; last = line; fflush() }'
tail -60 /var/log/install.log | cut -c1-300
[ -d "$full/System/Library/CoreServices/Finder.app" ] || { mount; ls -l "$full"; say "failed: no Finder on the disk"; exit 1; }
sed -n '/ProductBuildVersion/{n;s/.*<string>\(.*\)<.*/\1/p;}' "$full/System/Library/CoreServices/SystemVersion.plist" > /private/var/tmp/uvm-now
made=UVM-INSTALL
