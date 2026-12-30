#UVM-ORDERS puts all of 10.14 or 10.15 on an empty disk, as a Mac has it: APFS, laid out and filled by Apple's own installer, in the recovery of that release. The first MB of a disk; system-out.sh follows it there.
exec > /dev/console 2>&1 < /dev/null
echo; echo UVM-ORDERS answers
export PATH=/usr/bin:/bin:/usr/sbin:/sbin COMMAND_LINE_INSTALL=1 CM_BUILD=CM_BUILD
orders=$1
say() { echo "UVM-INSTALL $*"; }
full='/Volumes/Macintosh HD'
system() { for v in "$full" "$full "[0-9]*; do [ ! -d "$v/System/Library/CoreServices/Finder.app" ] || { full=$v; return 0; }; done; return 1; }
new= spare= big=
for d in 0 1 2 3 4 5 6 7 8 9; do case $(dd if=/dev/rdisk$d bs=512 count=1 2> /dev/null | head -c 9 | tr -d '\000') in UVM-BLANK) new=$d ;; UVM-SPARE) spare=$d ;; 'xar!'*) big=$d ;; esac; done
if [ -z "$spare" ]; then # an earlier start's installer got through
  i=0; until system || [ $i = 60 ]; do i=$((i + 1)); sleep 1; done
else
[ -n "$new" ] && [ -n "$big" ] || { diskutil list; say failed: a disk is missing; exit 1; }
# Apple's app of this release, as far as its installer asks for it, on the spare disk.
from='/Volumes/uvm-installer/Install macOS.app/Contents/SharedSupport'
newfs_hfs -v uvm-installer /dev/rdisk$spare && mkdir /Volumes/uvm-installer && mount -t hfs /dev/disk$spare /Volumes/uvm-installer && mkdir -p "$from" || { say failed: no spare disk; exit 1; }
dd if=/dev/disk$orders bs=1048576 skip=3 count=1 2> /dev/null | tr -d '\000' > /private/var/tmp/uvm-shared
while read -r name at size; do
  case $name in
    InstallESD.dmg) { dd bs="$at" count=1 of=/dev/null; dd bs=1048576 count=$((size / 1048576)); dd bs=$((size % 1048576)) count=1; } < /dev/disk$big 2> /dev/null > "$from/$name" ;;
    *) dd if=/dev/disk$orders bs=1048576 skip="$at" count=$(((size + 1048575) / 1048576)) 2> /dev/null | head -c "$size" > "$from/$name" ;;
  esac
  [ "$(($(wc -c < "$from/$name")))" = "$size" ] || { ls -l "$from"; say "failed: $name is not whole"; exit 1; }
done < /private/var/tmp/uvm-shared
ls -l "$from"
pkgutil --check-signature "$from/OSInstall.mpkg" | head -20
pkgutil --check-signature "$from/OSInstall.mpkg" | grep -q 'Apple Root CA' || { say failed: not signed by Apple; exit 1; }
diskutil partitionDisk disk$new 1 GPT APFS 'Macintosh HD' R
[ -d "$full" ] || { diskutil list; say failed: no empty disk; exit 1; }
diskutil list disk$new; mount | grep Volumes
say begins
installer -verboseR -allowUntrusted -pkg "$from/InstallInfo.plist" -target "$full" 2>&1 | awk '{ line = $0; sub(/[0-9.]+$/, "", line); if (line != last || ++n % 40 == 0) print "UVM-INSTALL " $0; last = line; fflush() }'
tail -60 /var/log/install.log | cut -c1-300
fi
# From 10.15 on the installer makes the volume that it is given the one for data, and the system's beside it is mounted under the same name with a number.
system || { mount; ls -l /Volumes "$full"; say "failed: no Finder on the disk"; exit 1; }
sed -n '/ProductBuildVersion/{n;s/.*<string>\(.*\)<.*/\1/p;}' "$full/System/Library/CoreServices/SystemVersion.plist" > /private/var/tmp/uvm-now
made=UVM-INSTALL
