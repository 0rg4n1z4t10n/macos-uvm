#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
vmsh -t 50 - <<'S'
export HOME=/var/root; S=/Library/Developer/PrivateFrameworks/CoreSimulator.framework/Versions/A/Resources/bin/simctl
date; uptime; $S list devices | grep Booted; id=$($S list devices | grep -oE '[0-9A-F-]{36}' | head -1)
( $S bootstatus $id & p=$!; sleep 4; kill $p ) 2>&1 | tail -5
ps axo pid,ppid,%cpu,time,rss,command | grep -vE "%CPU" | sort -k3 -nr | head -14 | sed -E 's#/uvm/runtime.*RuntimeRoot#RT#' | cut -c1-140
ps axo command | grep -c RuntimeRoot
L=/var/root/Library/Logs/CoreSimulator/$id; ls -la $L $L/CrashReporter/DiagnosticLogs /var/root/Library/Logs/DiagnosticReports | tail -25; grep -iE "backboard|metal|render|display" $L/system.log | tail -15 | cut -c1-260
tail -5 /var/root/Library/Logs/CoreSimulator/CoreSimulator.log | cut -c1-300
S
