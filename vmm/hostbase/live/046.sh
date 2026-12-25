# services: with from: host once more. In 040 launchd had started them, but its shell was from before the takeover and can't reach them (launchctl: 141, "Reentrancy
# avoided"), so here each question is a command of its own afterwards (uvm exec). Three Macs froze when a first uvm build began, so that one is watched. No network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
unset NET; rm -rf uvm-src uvm-home; mkdir -p uvm-home/cache; git init -q uvm-src; cd uvm-src
git fetch -q --depth 1 "https://github.com/$GITHUB_REPOSITORY" "$(sed -n "s/ services-from-host.patch//p" "$H/uvm/onto")" && git checkout -q FETCH_HEAD && git apply "$H/uvm/services-from-host.patch" || exit 1
W=$PWD B=$W/vmm/ci H=$W/vmm/hostbase; build || exit 1; cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c"
( time swift build --product uvm ) 2>&1 | grep "error\|Build\|real" | tail -20; uvm=$PWD/.build/debug/uvm; [ -x "$uvm" ] || exit 1; cd ..
export UVM_VMM_CORE=$W/vmm/hv/build/uvm-vmm-core UVM_START=$B/uvm-start UVM_VMM_TREE=$W/vmm UVM_HOME=$PWD/uvm-home
uvm() { perl -e 'alarm 100; exec @ARGV' "$uvm" "$@"; }
build_seen() { date +%T; "$uvm" build -t "local/$1" "$1" > build.txt 2>&1 & local p=$!
  while kill -0 $p 2> /dev/null; do echo "$(date +%T) $(ps axo %cpu,time,command -r | sed -n 2,4p | cut -c1-90 | tr '\n' '|') $(tail -1 build.txt | cut -c1-80)"; sleep 3; done; wait $p; echo "build: $?"; cat build.txt | cut -c1-160; }
try() { local n=$1 want=$2 label=$3; mkdir -p "$n"; printf 'from: host\nservices: [%s]\nlayer: {name: y%s}\n' "$n" "${n%%-*}" > "$n/uvm.yaml"
  build_seen "$n"
  for i in 1 2; do uvm run -d --name "s$i" "local/$n" -- /bin/sh -c 'sleep 90' 2>&1 | tail -1 | cut -c1-100; uvm exec "s$i" -- /bin/sh -c 'kill -USR1 1' 2>&1 | tail -2
    out=$( (time uvm exec "s$i" -- /bin/sh -c "i=0; until launchctl print system/$label > /dev/null 2>&1 || [ \$i = 60 ]; do i=\$((i + 1)); sleep 0.5; done; echo \"there after \$i halves of a second\"; $4") 2>&1)
    echo "$out" | grep -v "^user\|^sys\|^$" | tail -16 | cut -c1-180; if grep -q "$want" <<< "$out"; then echo "PASS: $n $i"; else echo "FAIL: $n $i"; uvm exec "s$i" -- /bin/launchctl list 2>&1 | head -12; fi; uvm rm -f "s$i" 2>&1 | tail -1; done; }
try code-signing "good 0, changed 1" com.apple.trustd 'cd /private/var/tmp; codesign -v /bin/ls; a=$?; cp /bin/ls changed; perl -0pi -e "s/usage: ls/usage: sl/" changed; codesign -v changed; echo "good $a, changed $?"'
try runner "3 of 3" com.apple.trustd 'n=0; for j in com.apple.securityd com.apple.trustd com.apple.bsd.dirhelper; do launchctl print system/$j > /dev/null && n=$((n + 1)); done; echo "$n of 3"; security list-keychains; launchctl list'
try disk-images "attached fine" com.apple.diskarbitrationd 'cd /private/var/tmp; mkdir -p f; echo fine > f/a; hdiutil create -quiet -fs HFS+ -srcfolder f -volname t t.dmg; hdiutil attach -nobrowse t.dmg | tail -1; echo "attached $(cat /Volumes/t/a)"'
rm -rf uvm-home uvm-src/.build
