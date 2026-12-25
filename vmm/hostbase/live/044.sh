# services: with from: host once more. In 040 launchd had started them, but its shell was from before the takeover and can't reach them (launchctl: 141, "Reentrancy
# avoided"), so here each question is a command of its own afterwards (uvm exec). With what 041 kept and today's base-spec.sh (users have names). No network.
cd "$GITHUB_WORKSPACE/out"; W=$PWD/kept B=$W/vmm/ci; export UVM_VMM_CORE=$W/vmm/hv/build/uvm-vmm-core UVM_START=$B/uvm-start UVM_VMM_TREE=$W/vmm UVM_HOME=$W/uvm-home
cp "$GITHUB_WORKSPACE/vmm/hostbase/base-spec.sh" "$W/vmm/hostbase/"
uvm() { perl -e 'alarm 100; exec @ARGV' "$W/uvm" "$@"; }
try() { local n=$1 want=$2 label=$3; mkdir -p "kept/$n"; printf 'from: host\nservices: [%s]\nlayer: {name: y%s}\n' "$n" "${n%%-*}" > "kept/$n/uvm.yaml"
  uvm build -t "local/$n" "kept/$n" 2>&1 | grep "ready\|built\|rror" | cut -c1-160
  for i in 1 2; do uvm run -d --name "s$i" "local/$n" -- /bin/sh -c 'sleep 90' 2>&1 | tail -1 | cut -c1-100; uvm exec "s$i" -- /bin/sh -c 'kill -USR1 1' 2>&1 | tail -2
    out=$( (time uvm exec "s$i" -- /bin/sh -c "i=0; until launchctl print system/$label > /dev/null 2>&1 || [ \$i = 60 ]; do i=\$((i + 1)); sleep 0.5; done; echo \"there after \$i halves of a second\"; $4") 2>&1)
    echo "$out" | grep -v "^user\|^sys\|^$" | tail -16 | cut -c1-180; if grep -q "$want" <<< "$out"; then echo "PASS: $n $i"; else echo "FAIL: $n $i"; uvm exec "s$i" -- /bin/launchctl list 2>&1 | head -12; fi; uvm rm -f "s$i" 2>&1 | tail -1; done; }
try code-signing "good 0, changed 1" com.apple.trustd 'cd /private/var/tmp; codesign -v /bin/ls; a=$?; cp /bin/ls changed; perl -0pi -e "s/usage: ls/usage: sl/" changed; codesign -v changed; echo "good $a, changed $?"'
try runner "3 of 3" com.apple.trustd 'n=0; for j in com.apple.securityd com.apple.trustd com.apple.bsd.dirhelper; do launchctl print system/$j > /dev/null && n=$((n + 1)); done; echo "$n of 3"; security list-keychains; launchctl list'
try disk-images "attached fine" com.apple.diskarbitrationd 'cd /private/var/tmp; mkdir -p f; echo fine > f/a; hdiutil create -quiet -fs HFS+ -srcfolder f -volname t t.dmg; hdiutil attach -nobrowse t.dmg | tail -1; echo "attached $(cat /Volumes/t/a)"'
