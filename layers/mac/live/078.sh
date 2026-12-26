# 10 and on: the Xcode stream's 810 (names on the network with Xcode's layer), from its own branch and with its own VMM, in a folder of its own.
#starts 2
xc=$GITHUB_WORKSPACE/xc; mkdir -p "$xc" && cd "$xc" || exit 1
for r in recovery-xcode:claude/recovery-xcode-uhz9gc vmm-src:v0.0.10; do
  [ -d "$xc/${r%%:*}-tree" ] || git clone -q --depth 1 -b "${r#*:}" "https://github.com/$GITHUB_REPOSITORY" "$xc/${r%%:*}-tree" || exit 1
done
ln -sfn "$xc/recovery-xcode-tree/recovery-xcode" "$xc/recovery-xcode"
export GITHUB_WORKSPACE=$xc VMM=$xc/vmm-src-tree/vmm OSXKVM=${OSXKVM:-} LOGS=$OUT/log
export OUT=$xc/out; mkdir -p "$OUT/log"; cd "$OUT"
for n in 800 810; do echo "== $n after $SECONDS s"; perl -e 'alarm 1500; exec @ARGV' bash "$xc/recovery-xcode/live/$n.sh" 2>&1 | cut -c1-400; done
cp log/810-* "$LOGS/" 2> /dev/null; true
