#now
cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py; pkill -f cmd-24[34]
"$VMM/ci/vmsh.py" --put $R/guest/tcpd.pl /tmp/tcpd.pl;  "$VMM/ci/vmsh.py" -t 10 '(perl /tmp/tcpd.pl < /dev/null > /tmp/tcpd.txt 2>&1 &); sleep 1; cat /tmp/tcpd.txt'
$g -t 30 'uptime'; tar -C $R -czf app.tgz app; $g -i app.tgz 'cd /uvm; rm -rf app; tar xz; ls app'
$g -t 270 'bash /usr/local/uvm/tools.sh; uptime'
