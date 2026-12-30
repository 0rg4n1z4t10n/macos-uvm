#!/bin/bash
# old.sh APP OUT VERSION...: on a Mac, with graphics drivers in every release, whether the app fetches macOS 11's parts by itself, joins the kernel, places it and makes the system disk. Apple's files stay in a folder that is deleted at the end; OUT gets names, sizes and hashes.
set -uo pipefail
export OLD_GRAPHICS=on; helpers=$1/Contents/Helpers out=$2; shift 2; mkdir -p "$out"; bad=0; tool=$helpers/uvm-boot-test
for v; do
  to=$(mktemp -d); export UVM_CACHE=$to UVM_MACOS=$v; began=$SECONDS
  step() { local n=$1; shift; "$@" > "$to/$n.log" 2>&1; local r=$?; echo "$v $n: $r after $((SECONDS - began)) s"; grep -v "^progress\|^a task\|^app " "$to/$n.log" | tail -"${last:-6}" | cut -c1-300; [ $r = 0 ] || bad=1; return $r; }
  { step fetch "$tool" fetch && step fetch-base "$tool" fetch-base && last=9 step base "$tool" prepare-base "$helpers" && mkdir "$to/placed" && step place "$tool" place "$to/placed" 2 "+gfx +fine"
    (cd "$to" && for f in kernel.raw devicetree.raw ramdisk.raw trustcache.raw base-trustcache.raw base-changed.raw base-trust.raw base.dmg base.img; do [ -f $f ] && echo "$v $f $(stat -f %z $f) $(shasum -a 256 $f | cut -c1-16)"; done; grep -h "FontWorker\|xtyped" base-jobs.txt | cut -c1-60 | sort -u; du -sm . | cut -f1 | sed 's/$/ MB in the folder/')
  } 2>&1 | tee "$out/$v.txt"
  case $v in 11.0*|11.1|11.2*) grep -q "lengthened: 1" "$out/$v.txt" || { echo "$v: the drivers get the older records for pictures"; bad=1; } ;; esac
  grep -q ": [1-9][0-9]* after" "$out/$v.txt" && bad=1
  "$tool" clean > /dev/null 2>&1; rm -rf "$to"
done
exit $bad
