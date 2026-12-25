#!/bin/bash
# In the VM: create an iPhone Simulator, start it, and say how far it got.
S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
here=$(cd "$(dirname "$0")" && pwd)
: "${HOME:=/var/root}"; export HOME
rt=$($S list runtimes | grep -oE 'com\.apple\.CoreSimulator\.SimRuntime\.iOS[0-9-]*' | head -1)
echo "runtime: $rt"
id=$($S list devices | grep uvm-iphone | grep -oE '[0-9A-F-]{36}' | head -1)
[ -n "$id" ] || id=$($S create uvm-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$rt")
echo "device: $id"
for _ in 1 2 3; do
  t=$SECONDS; $S boot "$id" 2> /tmp/boot.err; rc=$?; echo "boot rc $rc after $((SECONDS - t)) s"; [ $rc = 0 ] && break
  head -3 /tmp/boot.err
done
[ $rc = 0 ] || exit 1
$S list devices | grep "$id"
$S bootstatus "$id" > /tmp/bs.txt 2>&1 & p=$!
"$here/profile.sh" $p > /tmp/profile.txt 2>&1 &
for _ in $(seq "${WAIT:-60}"); do kill -0 $p 2> /dev/null || break; sleep 1; done
echo "bootstatus after $((SECONDS - t)) s"; tail -5 /tmp/bs.txt
echo "== where the time went"; cat /tmp/profile.txt; echo "== phases"; grep -vE '^\s*$' /tmp/bs.txt | cut -c1-150 | uniq | tail -60
kill -0 $p 2> /dev/null || { $S io "$id" screenshot /uvm/tmp/shot.png; ls -la /uvm/tmp/shot.png; }
echo "== processes"; ps axo pid,ppid,%cpu,rss,command | grep -iE "sim" | grep -v grep | cut -c1-170 | head -40
echo "== processor time"; ps axo time,rss,command | sort -r | head -20 | cut -c1-150
echo "== CoreSimulator.log"; grep -v 'Vision Pro' "$HOME"/Library/Logs/CoreSimulator/CoreSimulator.log | tail -40 | cut -c1-400
echo "== crashes"; ls -t /Library/Logs/DiagnosticReports "$HOME"/Library/Logs/DiagnosticReports 2> /dev/null | head
