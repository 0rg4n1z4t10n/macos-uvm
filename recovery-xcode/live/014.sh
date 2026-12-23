#now
trap 'echo "[exit]"' EXIT
cd "$OUT"; sudo umount -f /tmp/rec; sudo umount -f /tmp/rec 2>/dev/null
c=$(diskutil list | awk '/APFS Volume macOS Base System/ {print $NF}'); echo "volumes: $c"
[ -n "$c" ] || { hdiutil attach -nobrowse -readonly -noverify -nomount -imagekey diskimage-class=CRawDiskImage BaseSystem.cdr; c=$(diskutil list | awk '/APFS Volume macOS Base System/ {print $NF}'); }
mkdir -p /tmp/rec; sudo mount -t apfs -o ro,nobrowse /dev/$(echo $c | awk '{print $1}') /tmp/rec; ls /tmp/rec | head -30
bash cmd-12.sh
