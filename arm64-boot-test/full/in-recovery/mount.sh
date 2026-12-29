n=0
while :; do
	for d in 0 1 2 3 4 5 6 7 8 9; do [ -e /dev/disk${d}s4 ] && break 2; done
	n=$((n + 1)); [ $n -gt 500 ] && exit 3
	/bin/sleep 0.01
done
/sbin/mount_apfs -o ro,nobrowse /dev/disk${d}s3 /System/Volumes/Preboot || exit 4
/sbin/mount_apfs -o ro,nobrowse /dev/disk${d}s1 /System/Volumes/FieldService || exit 5
