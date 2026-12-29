# After install.sh or update.sh, in the same shell: our agent on the system in $full where it isn't there yet, and what our monitor needs to start it, from an APFS disk that only a macOS can read,
# on a disk of its own: a line with the volume's UUID and the kernel's size, and 1 MB behind it the kernel.
data=$full; [ ! -d '/Volumes/Macintosh HD - Data' ] || data='/Volumes/Macintosh HD - Data'
[ -d "$data/private/var/db" ] || data="$full/System/Volumes/Data"
out=; for d in 0 1 2 3 4 5 6 7 8 9; do case $(dd if=/dev/rdisk$d bs=512 count=1 2> /dev/null | head -c 10) in UVM-SYSTEM) out=$d ;; esac; done
kernel=$full/System/Library/PrelinkedKernels/prelinkedkernel
mount; diskutil apfs list; df -m "$full" "$data"
if [ -n "$out" ] && [ ! -e "$data/Library/LaunchDaemons/com.github.uvm.agent.plist" ]; then
  mkdir -p "$data/usr/local/uvm" "$data/Library/LaunchDaemons"
  for n in 1 2; do name=uvm-init; [ $n = 1 ] || name=uvm-hand; dd if=/dev/rdisk$orders bs=1048576 skip=$n count=1 of="$data/usr/local/uvm/$name" 2> /dev/null; chmod 755 "$data/usr/local/uvm/$name"; done
  touch "$data/private/var/db/.AppleSetupDone"
  { echo '<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>'
    echo '<key>Label</key><string>com.github.uvm.agent</string><key>RunAtLoad</key><true/><key>StandardErrorPath</key><string>/dev/console</string><key>ProgramArguments</key><array>'
    for d in /usr/local/uvm/uvm-init agent --no-vsock --mux disk; do echo "<string>$d</string>"; done; echo '</array></dict></plist>'; } > "$data/Library/LaunchDaemons/com.github.uvm.agent.plist"
  chown -R 0:0 "$data/usr/local/uvm" "$data/Library/LaunchDaemons/com.github.uvm.agent.plist"; chmod 644 "$data/Library/LaunchDaemons/com.github.uvm.agent.plist"
fi
ls -l "$kernel" "$full/private/var/db/dyld" "$data/private/var/db/dyld"
if [ -n "$out" ]; then
  id=$(diskutil info "$full" | sed -n 's/^ *Volume UUID: *//p')
  [ -s "$kernel" ] && [ -n "$id" ] || { diskutil info "$full"; echo "$made failed: no kernel on it"; exit 1; }
  dd if="$kernel" of=/dev/rdisk$out bs=1048576 seek=1 conv=sync 2> /dev/null
  printf 'UVM-SYSTEM %s %s\n' "$id" "$(stat -f %z "$kernel")" | dd of=/dev/rdisk$out bs=512 conv=sync 2> /dev/null
fi
sync
[ "$data" = "$full" ] || diskutil unmount "$data" || diskutil unmount force "$data"
umount "$full" || diskutil unmount force "$full"
sync; echo "$made made $(sed -n 1p /private/var/tmp/uvm-now 2> /dev/null)"
echo UVM-APPS end
exit 0
