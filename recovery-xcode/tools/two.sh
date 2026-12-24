#!/bin/bash
# two.sh: $OUT/second.raw, one writable disk with the work disk (work.dmg) and a copy of the iOS runtime's disk
T=$(cd "$(dirname "$0")" && pwd); cd "$OUT" || exit 1
t=$SECONDS; d=$(hdiutil attach -nobrowse -noverify -nomount work.dmg | awk 'NR==1 {print $1}')
part() { diskutil list "$1" | awk '/Apple_APFS / {print "/dev/r" $NF; exit}'; }
w=$(part "$d") r=$(part "$("$T/runtimedisk.sh")"); echo "work $w, runtime $r"
sudo python3 "$T/onedisk.py" second.raw "$w" "$r"; hdiutil detach "$d" > /dev/null
sudo chown "$(id -u)" second.raw; ls -las second.raw; echo "one disk in $((SECONDS - t)) s"
