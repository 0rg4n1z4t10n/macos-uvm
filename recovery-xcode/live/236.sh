#now
cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools
pkill -f cmd-235.sh; cp vm/serial.log serial-223.log; for i in 1; do "$VMM/ci/vmsh.py" -t 8 'sync; echo synced'; done; $T/vm.sh stop
m=$(mktemp -d); d=$(hdiutil attach -nobrowse -owners on -mountpoint "$m" work.dmg | awk 'NR==1 {print $1}'); sudo cp $m/tmp/shot.png log/shot3.png; sudo chown runner log/shot3.png; ls -la log/shot3.png; sudo du -sh $m/root $m/work; df -h $m | tail -1; hdiutil detach $d > /dev/null
