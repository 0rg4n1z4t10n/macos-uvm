#now
cd "$OUT"; pkill -f cmd-303; pkill -f vm.sh; $GITHUB_WORKSPACE/recovery-xcode/tools/vm.sh stop; ls -la *.raw *.dmg
while pgrep -f cmd-301.sh > /dev/null; do sleep 2; done; ls -la *.raw *.dmg; tail -5 log/301.log; df -h . | tail -1
