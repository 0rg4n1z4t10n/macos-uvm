#!/bin/bash
# vzsym.sh REPORT.ips: for each crashed-thread frame inside VZ's VM process,
# show lldb's lookup, the instructions around it and the C strings its
# function refers to (assert messages), so a stripped crash can be read.
bin=/System/Library/Frameworks/Virtualization.framework/Versions/A/XPCServices/com.apple.Virtualization.VirtualMachine.xpc/Contents/MacOS/com.apple.Virtualization.VirtualMachine
base=$(otool -l "$bin" | awk '/segname __TEXT$/ {getline; print $2; exit}')
base=${base:-0x100000000}
python3 - "$1" <<'PY' | head -6 | while read -r off; do
import json, sys
t = open(sys.argv[1], errors="replace").read().partition("\n")[2]
r = json.loads(t)
imgs = r.get("usedImages", [])
for th in r.get("threads", []):
    if th.get("triggered"):
        for f in th.get("frames", []):
            i = f.get("imageIndex", -1)
            if 0 <= i < len(imgs) and imgs[i].get("name", "").startswith("com.apple.Virtualization.VirtualMachine"):
                print(hex(f["imageOffset"]))
PY
  a=$(printf '0x%x' $((base + off)))
  echo "---- frame at +$off ($a)"
  lldb --batch "$bin" -o "image lookup -a $a" -o "disassemble -s $((a - 48)) -c 22" -o "disassemble -a $a" 2>/dev/null |
    awk -v A="$a" '
      /^\(lldb\) disassemble -a/ {fn=1; next}
      fn && /"/ {s[++n]=$0; next}
      fn {next}
      {print}
      END {for (i = 1; i <= n && i <= 25; i++) print "  str:", s[i]}' | grep -v '^(lldb) target create' | cut -c1-200
done
