# services: with from: host through uvm (vmm/hostbase/uvm/services-from-host.patch): three images on the host's files, each with one of uvm's groups of
# Apple's services, and the commands that need them. Every start is asked twice, the second time with all layers there. No network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build || exit 1
unset NET; rm -rf uvm-src; git init -q uvm-src; cd uvm-src
git fetch -q --depth 1 "https://github.com/$GITHUB_REPOSITORY" "$(cat "$H/uvm/onto")" && git checkout -q FETCH_HEAD && git apply "$H/uvm/services-from-host.patch" || exit 1
( time swift build --product uvm ) 2>&1 | grep "error\|Build\|real" | tail -20; uvm=$PWD/.build/debug/uvm; [ -x "$uvm" ] || exit 1
cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c"; R=$PWD/vmm/recovery/services; cd ..
uvm() { perl -e 'alarm 150; exec @ARGV' "$uvm" "$@"; }
export UVM_VMM_CORE=$W/vmm/hv/build/uvm-vmm-core UVM_START=$B/uvm-start UVM_VMM_TREE=$W/vmm UVM_HOME=$PWD/uvm-home UVM_SERVICE_RECIPES=$R
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fi; }
try() { local n=$1 want=$2; mkdir -p "image-$n"; printf 'from: host\nservices: [%s]\nlayer: {name: x%s}\n' "$n" "${n%%-*}" > "image-$n/uvm.yaml"
  ( time "$uvm" build -t "local/$n" "image-$n" ) 2>&1 | grep -v "^user\|^sys\|^$" | tail -8 | cut -c1-200
  for i in 1 2; do out=$( (time uvm run --rm --timing "local/$n" -- /bin/sh -c "$3") 2>&1); echo "$out" | grep -v "^user\|^sys\|^$" | tail -14 | cut -c1-200; check "$n $i" 'grep -q "$want" <<< "$out"'; done; }
try code-signing "good 0, changed 1" 'cd /private/var/tmp; ps -p 1 -o comm=; codesign -v /bin/ls; a=$?; cp /bin/ls changed; perl -0pi -e "s/usage: ls/usage: sl/" changed; codesign -v changed; echo "good $a, changed $?"'
try disk-images "attached fine" 'cd /private/var/tmp; mkdir f; echo fine > f/a; hdiutil create -quiet -fs HFS+ -srcfolder f -volname t t.dmg && hdiutil attach -nobrowse t.dmg | tail -1 && echo "attached $(cat /Volumes/t/a)"'
try runner "3 of 3" 'n=0; for j in com.apple.securityd com.apple.trustd com.apple.bsd.dirhelper; do launchctl print system/$j > /dev/null && n=$((n + 1)); done; echo "$n of 3"; security list-keychains; ps ax -o comm= | sort | uniq -c | sort -rn | head -20'
rm -rf uvm-home
