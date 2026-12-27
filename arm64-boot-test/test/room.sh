#!/bin/bash
# room.sh HOSTFS: free space on a disk of hostfs changes nothing without the line for it, costs no room in the file, and leaves a volume that fsck_hfs finds nothing wrong with.
set -euo pipefail
hostfs=${1:?hostfs}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/a/b"; for i in $(seq 300); do echo "$i" > "$t/a/b/$i"; done; head -c 3000000 /dev/urandom > "$t/a/large"
printf 'volume\tuvm\nowner\troot\ntree\t%s\t/\tall\n' "$t/a" > "$t/spec"
{ printf 'room\t700\n'; cat "$t/spec"; } > "$t/spec-room"
"$hostfs" image "$t/spec" "$t/plain" > "$t/facts"
"$hostfs" image "$t/spec-room" "$t/room" > "$t/facts-room"
size() { stat -c %s "$1"; }
[ $(($(size "$t/room") - $(size "$t/plain"))) -ge $((700 << 20)) ]
[ $(($(stat -c %b "$t/room") * 512)) -lt $((20 << 20)) ]
for d in plain room; do
  read -r first last < <(python3 -I -c 'import struct, sys; print(*struct.unpack("<QQ", open(sys.argv[1], "rb").read(2048)[1056:1072]))' "$t/$d")
  dd if="$t/$d" of="$t/$d-volume" bs=1M skip=$((first * 512)) count=$(((last - first + 1) * 512)) iflag=skip_bytes,count_bytes conv=sparse status=none
done
free=$(python3 -I -c 'import struct, sys; d = open(sys.argv[1], "rb").read(1536)[1024:]; assert d[:2] == b"H+"; print(struct.unpack(">I", d[48:52])[0] * struct.unpack(">I", d[40:44])[0] >> 20)' "$t/room-volume")
[ "$free" = 700 ]
if command -v fsck.hfsplus > /dev/null; then for d in plain room; do fsck.hfsplus -fn "$t/$d-volume" > "$t/log" 2>&1 || { cat "$t/log"; exit 1; }; done; else echo "no fsck.hfsplus here"; fi
echo "room: ok"
