cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
tar -C $R -czf app.tgz app; $g -i app.tgz 'cd /uvm; rm -rf app; tar xz; ls app'
$g -t 280 'bash /usr/local/uvm/tools.sh; uptime'
