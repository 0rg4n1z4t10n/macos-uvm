#!/bin/bash
# Every 10 s, grab a VNC frame from PORT into DIR as PNG, for SECS seconds.
here=$(cd "$(dirname "$0")" && pwd)
port=$1 dir=$2 secs=$3; mkdir -p "$dir"
for ((t = 5; t <= secs; t += 10)); do
  sleep $(( t == 5 ? 5 : 10 ))
  f=$(printf "%s/vnc-%03d" "$dir" "$t")
  python3 "$here/vncshot.py" "$port" "$f.ppm" >/dev/null 2>>"$dir/vncshot.err" &&
    sips -s format png "$f.ppm" --out "$f.png" >/dev/null 2>&1 && rm -f "$f.ppm"
done
