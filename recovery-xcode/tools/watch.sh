#!/bin/bash
# watch.sh RESULT_FILE MINUTES [EXTRA_FILE]: follow a job started in the VM
# until RESULT_FILE says "rc N", showing load and the busiest processes.
g=$(cd "$(dirname "$0")" && pwd)/gsh.py; end=$((SECONDS + $2 * 60))
while [ $SECONDS -lt $end ]; do
  o=$("$g" -t 40 "cat $1; ${3:+tail -c 300 $3 | tr '\n' ' '; echo;} uptime | sed 's/.*averages:/load/'; ps axo %cpu,time,rss,command | sort -nr | head -6 | sed -E 's#/uvm/runtime.*RuntimeRoot#RT#; s#/uvm/xcode/Xcode.app/Contents/Developer|/uvm/Xcode.app/Contents/Developer#DEV#g' | cut -c1-110")
  echo "-- $(date +%T)"; echo "$o"; echo "$o" | grep -q ": rc [0-9]" && exit 0
  sleep 25
done; exit 1
