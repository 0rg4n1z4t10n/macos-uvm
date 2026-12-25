# The runner's list (few) stops before the disk (525). What do the kept drivers link against that it leaves out? With that back in, does it start?
# If not, which of three groups does it need? Then pages with 128 MB of page structs at the start, the rest of them made one by one when needed.
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
export EXTRA=+nest; list=$W/vmm/kernel/sets/runner.txt; plist() { python3 "$W/vmm/kernel/kcplist.py" kit/boot.kc --needs "$list"; }
python3 "$W/vmm/kernel/kcplist.py" kit/boot.kc --needs "$W/vmm/kernel/sets/nosandbox.txt" | sed "s/^/NOSANDBOX NEEDS /"
for _ in 1 2 3 4; do plist | sed 's/^/NEEDS /'; plist | cut -d' ' -f1 | sort -u > more.txt; [ -s more.txt ] || break; cat more.txt >> "$list"; done
short=$(cat "$list"); all=$W/vmm/kernel/sets/product.txt; grep -vxFf "$list" "$all" > out.txt; wc -l < out.txt
starts() { pages new+ready+few; grep "^ROW" log/rows.txt | tail -1 | grep -q "few-p  *[0-9]"; }
if starts; then cat out.txt; else
  for g in 'Storage|SCSI|KeyStore|SEP|SSE|Slave|Xsan' 'USB|HID|Bluetooth|GameController' 'ACPI|BusPower|Cyrus|mDNS|watchdog|TimeSync'; do
    { echo "$short"; grep -E "$g" out.txt; } > "$list"; if starts; then echo "STARTS with $g"; else echo "STOPS with $g"; fi; done; fi
pages new+ready+low128; cat log/rows.txt
