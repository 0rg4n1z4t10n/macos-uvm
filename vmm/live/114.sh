#now
# A faster way than ditto to put Apple's volumes in a larger container: asr, block by block. Runs beside 113, then waits for it.
cd "$OUT"; R="$GITHUB_WORKSPACE/vmm/recovery"
attach() { hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage "$@" | awk 'NR==1 {print $1}'; }
rm -f asr.cdr; truncate -s 3072m asr.cdr; o=$(attach asr.cdr); s=$(attach -readonly vm/BaseSystem.cdr)
diskutil partitionDisk "$o" GPT APFS uvm-first R | tail -1
python3 "$R/volumes.py" "$s"; python3 "$R/volumes.py" "$o"
sv=$(python3 "$R/volumes.py" "$s" | awk -F'\t' '$2 ~ /Base System/ {print $1}'); ov=$(python3 "$R/volumes.py" "$o" | awk 'NR==1 {print $1}')
store=$(diskutil list "$o" | awk '$2 == "Apple_APFS" {print $NF; exit}')
( time perl -e 'alarm 240; exec @ARGV' sudo asr restore --source "/dev/$sv" --target "/dev/$ov" --erase --noprompt --noverify ) 2>&1 | tr '\r' '\n' | tail -25
diskutil apfs list "$(python3 "$R/volumes.py" "$o" | awk 'NR==1 {print $1}' | sed -E 's/s[0-9]+$//')" 2>&1 | head -40
diskutil apfs list "${sv%s*}" | head -40
hdiutil detach -force "$o"; hdiutil detach -force "$s"
while pgrep -f cmd-113.sh > /dev/null; do sleep 2; done
