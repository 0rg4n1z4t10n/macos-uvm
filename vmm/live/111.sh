#now
# Why growing the image's APFS container fails, and which size works.
R="$GITHUB_WORKSPACE/vmm/recovery"
for size in 2048 1600 3000; do
  echo "== $size MB"; rm -f grow.cdr; cp -c vm/BaseSystem.cdr grow.cdr
  python3 "$R/gptgrow.py" grow.cdr $((size << 20))
  d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage grow.cdr | awk 'NR==1 {print $1}')
  s=$(diskutil list "$d" | awk '$2 == "Apple_APFS" {print $NF; exit}'); began=$(date '+%Y-%m-%d %H:%M:%S')
  diskutil apfs resizeContainer "$s" 0 2>&1 | tail -4
  log show --start "$began" --style compact --predicate '(sender CONTAINS "apfs") OR (process == "diskmanagementd") OR (eventMessage CONTAINS "spaceman") OR (process CONTAINS "apfs")' 2>/dev/null | grep -v -i "keybag\|mount-complete\|xattr" | cut -c1-230 | tail -${LINES_MAX:-25}
  diskutil info "$s" | grep -i "disk size"; hdiutil detach "$d" > /dev/null
done
d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage vm/BaseSystem.cdr | awk 'NR==1 {print $1}'); v=$(python3 "$R/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}')
diskutil apfs list | head -40; sudo mkdir -p /tmp/bs; sudo mount -t apfs -o rdonly "/dev/$v" /tmp/bs
echo "== where the space goes (MB)"; sudo du -xm -d 3 /tmp/bs | sort -rn | head -45; sudo umount /tmp/bs; hdiutil detach "$d" > /dev/null
