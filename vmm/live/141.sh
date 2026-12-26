# Where the packed size goes: 0.3 GB more with the library cache unpacked, also with the free space cleared.
. "$GITHUB_WORKSPACE/vmm/ci/image.sh"
down; [ -f z.cdr ] || { echo "no z.cdr"; exit 1; }
d=$(hdiutil attach -nobrowse -noverify -nomount -imagekey diskimage-class=CRawDiskImage z.cdr | awk 'NR==1 {print $1}')
v=$(python3 "$GITHUB_WORKSPACE/vmm/recovery/volumes.py" "$d" | awk -F'\t' '$2 ~ /Base System/ {print $1}'); m=$(mktemp -d); sudo mount -t apfs -o rdonly "/dev/$v" "$m"
diskutil apfs list "${v%s*}" | grep -iE "volume disk|name:|consumed|not allocated|snapshot"; diskutil apfs listSnapshots "$v" | head -20
sudo du -xsm "$m"; sudo du -xm -d 3 "$m" | sort -rn | head -25
python3 - "$m" <<'P'
import os, subprocess, sys
c = sys.argv[1] + "/System/Library/dyld/"
for n in sorted(os.listdir(c)):
    if os.path.getsize(c + n) > 1 << 20: print(n, os.path.getsize(c + n), "zstd -3", len(subprocess.run(["zstd", "-3", "-T0", "-c", c + n], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout))
P
python3 - z.cdr <<'P'
import collections, subprocess, sys
f = open(sys.argv[1], "rb"); at = 0; rows = []
while (b := f.read(64 << 20)):
    rows.append((len(subprocess.run(["zstd", "-1", "-T0", "-c"], input=b, stdout=subprocess.PIPE).stdout) >> 20)); at += len(b)
print("MB packed for each 64 MB of the disk:", *rows, "sum", sum(rows))
P
sudo umount "$m"; hdiutil detach "$d" > /dev/null
