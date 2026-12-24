cd "$OUT"; R=$GITHUB_WORKSPACE/recovery-xcode; T=$R/tools; g=$T/gsh.py
cat > fix.sh <<'S'
d=/tmp/uvm-root; $1/tools/directory.sh $d; install -o root -g wheel -m 755 $1/guest/* $d/usr/local/uvm/
S
$T/withroot.sh "$PWD/root.raw" sudo bash fix.sh $R
export NORUNTIME=1 MEM=9216 BOOT_ARGS="launchd_log_serial=0"; $T/boot.sh "$PWD/runtime.raw,ro" "$PWD/xcode.dmg"
$g -t 60 'id; time id nobody; ifconfig en0 | grep inet; dscl . -list /Users | head -3'
$g -t 100 "$(cat $R/guest/simboot.sh | sed 's/WAIT:-60/WAIT:-1/')" | head -5
