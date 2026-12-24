#now
cd "$OUT"; grep -a -B4 -A4 "AMFI: code sig\|corpse" vm/serial.log | grep -v "audio" | cut -c1-300 | head -70; echo; tail -3 vm/serial.log | cut -c1-200
grep -a "sysmond\|nfs " vm/serial.log | tail -4 | cut -c1-200
"$VMM/ci/vmsh.py" -t 10 'ps axo pid,stat,etime,command | grep -vE "\[|/System/Library|/usr/libexec" | tail -15; find /Library/Logs /var/root/Library/Logs -name "*.ips"'
