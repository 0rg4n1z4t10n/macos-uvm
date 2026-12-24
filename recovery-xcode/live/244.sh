cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
"$VMM/ci/vmsh.py" -t 20 "ifconfig en0; ps ax | grep tcpd"
tar -C $R -czf app.tgz app; $g -i app.tgz 'cd /uvm; rm -rf app; tar xz; ls app'
$g -t 285 'bash /usr/local/uvm/tools.sh; uptime'
