#now
cd "$OUT"; vmsh() { "$VMM/ci/vmsh.py" "$@"; }; R=$GITHUB_WORKSPACE/recovery-xcode
pkill -f cmd-215.sh; pkill -f vmsh.py; sleep 1
vmsh --put $R/guest/tools.sh /uvm/tools.sh; vmsh -t 280 'bash /uvm/tools.sh; tail -5 /tmp/bs.txt; cat /tmp/shot.txt'
