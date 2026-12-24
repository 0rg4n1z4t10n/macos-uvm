#now
while pgrep -f cmd-202.sh > /dev/null; do sleep 1; done
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }
vmsh -t 60 - <<'S'
export HOME=/var/root
L=/var/root/Library/Logs/CoreSimulator; ls -laR $L | head -20
id=$(ls $L | grep - | head -1); tail -40 "$L/$id/system.log" 2>&1 | cut -c1-300
find /Library/Logs /var/root/Library/Logs -name "*.ips" | head; for f in $(find /Library/Logs /var/root/Library/Logs -name "*launchd_sim*.ips" | head -1); do head -c 3500 "$f"; done
find /uvm/runtime/ -name launchd_sim 2>/dev/null | head -2
S
grep -aE "launchd_sim|SimLaunchHost|AMFI|Sandbox|deny" vm/serial.log | tail -25 | cut -c1-260
