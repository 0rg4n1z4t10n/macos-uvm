cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; R=$GITHUB_WORKSPACE/recovery-xcode
tar -C $R -czf app.tgz app; vmsh --put app.tgz /uvm/app.tgz; vmsh --put $R/guest/app.sh /uvm/app.sh; vmsh -t 20 'cd /uvm; rm -rf app; tar xzf app.tgz; ls app'
vmsh -t 170 /usr/local/uvm/tools.sh
