cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
$T/watch.sh /tmp/sim.txt 14
$g -t 60 'grep -B3 -A12 "Install Failed" /uvm/work/sim.log | cut -c1-200 | head -30; DEVELOPER_DIR=/uvm/Xcode.app/Contents/Developer xcodebuild -checkFirstLaunchStatus; echo "first launch status rc $?"'
