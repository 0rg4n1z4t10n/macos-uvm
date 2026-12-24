#now
cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py; pkill -f cmd-246
$g -t 30 'uptime'; tar -C $R -czf app.tgz app; $g -i app.tgz 'cd /uvm; rm -rf app; tar xz; ls app'
$g -t 270 'bash /usr/local/uvm/tools.sh; uptime'
