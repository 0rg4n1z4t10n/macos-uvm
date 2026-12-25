# from: host in uvm's runner layers branch with vmm/hostbase/uvm/services-from-host.patch, that tree's own VMM and guest programs too: what identifies this
# Mac's macOS (to compare with another Mac's), services: with three groups of Apple's services, and a shared folder (-v) both ways, live and :ro. No network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
unset NET; rm -rf uvm-src uvm-home; mkdir -p uvm-home/cache; git init -q uvm-src; cd uvm-src
git fetch -q --depth 1 "https://github.com/$GITHUB_REPOSITORY" "$(cat "$H/uvm/onto")" && git checkout -q FETCH_HEAD && git apply "$H/uvm/services-from-host.patch" || exit 1
W=$PWD B=$W/vmm/ci H=$W/vmm/hostbase; build || exit 1; cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c"
echo "MAC $(system_profiler SPHardwareDataType | awk '/Hardware UUID/ {print $3}' | shasum | cut -c1-12) $(sw_vers -buildVersion) $(diskutil info / | awk '/Sealed/ {print "sealed: " $2}') $(stat -f 'made %SB' /System/Volumes/Data) $(uname -v | cut -c1-60)"
find /System/Volumes/Preboot /usr/standalone -iname '*root_hash*' 2> /dev/null | while read -r f; do ls -l "$f"; shasum -a 256 "$f"; done | head -6
for f in full small; do CACHE=$OUT/uvm-home/cache/host "$H/hostbase.sh" recipe $f 2> /dev/null | sed "s/^/RECIPE /"; done
( time swift build --product uvm ) 2>&1 | grep "error\|Build\|real" | tail -20; uvm=$PWD/.build/debug/uvm; [ -x "$uvm" ] || exit 1; cd ..
uvm() { perl -e 'alarm 150; exec @ARGV' "$uvm" "$@"; }
export UVM_VMM_CORE=$W/vmm/hv/build/uvm-vmm-core UVM_START=$B/uvm-start UVM_VMM_TREE=$W/vmm UVM_HOME=$PWD/uvm-home
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fi; }
tidy() { grep -v "^user\|^sys\|^$" | tail -"$1" | cut -c1-200; }
image() { mkdir -p "image-$1"; printf 'from: host\n%blayer: {name: x%s}\n' "$2" "${1%%-*}" > "image-$1/uvm.yaml"; ( time "$uvm" build -t "local/$1" "image-$1" ) 2>&1 | grep --line-buffered -v "^user\|^sys\|^$" | cut -c1-200; }
try() { local n=$1 want=$2; image "$n" "services: [$n]\n"
  for i in 1 2; do out=$( (time uvm run --rm --timing "local/$n" -- /bin/sh -c "$3") 2>&1); echo "$out" | tidy 14; check "$n $i" 'grep -q "$want" <<< "$out"'; done; }

image plain ""; mkdir -p share; echo from-the-mac > share/a
( time uvm run --rm -v "$PWD/share:/Volumes/s" local/plain -- /bin/sh -c 'cat /Volumes/s/a; echo from-the-guest > /Volumes/s/b; mount | grep /Volumes/s' ) 2>&1 | tee v.txt | tidy 10
check "-v: the guest reads the Mac's file" 'grep -q from-the-mac v.txt'; check "-v: the Mac reads the guest's file" 'grep -q from-the-guest share/b'
uvm run --rm -v "$PWD/share:/Volumes/s:ro" local/plain -- /bin/sh -c 'cat /Volumes/s/a; echo no > /Volumes/s/c; echo no > /Volumes/s/a; rm /Volumes/s/b; echo ended' 2>&1 | tee ro.txt | tidy 8
check "-v :ro: reads, and no write arrives" 'grep -q from-the-mac ro.txt && grep -q ended ro.txt && [ ! -e share/c ] && [ -e share/b ] && grep -q from-the-mac share/a'
uvm run -d --name live -v "$PWD/share:/Volumes/s" local/plain -- /bin/sh -c 'until [ -e /Volumes/s/go ]; do sleep 0.2; done; cat /Volumes/s/go > /Volumes/s/back; sleep 60' 2>&1 | tidy 3
echo while-it-runs > share/go; for _ in $(seq 40); do [ -s share/back ] && break; sleep 0.25; done
check "-v: changes arrive on both sides while the VM runs" 'grep -q while-it-runs share/back'; uvm rm -f live 2>&1 | tail -1

try code-signing "good 0, changed 1" 'cd /private/var/tmp; ps -p 1 -o comm=; codesign -v /bin/ls; a=$?; cp /bin/ls changed; perl -0pi -e "s/usage: ls/usage: sl/" changed; codesign -v changed; echo "good $a, changed $?"'
try disk-images "attached fine" 'cd /private/var/tmp; mkdir f; echo fine > f/a; hdiutil create -quiet -fs HFS+ -srcfolder f -volname t t.dmg && hdiutil attach -nobrowse t.dmg | tail -1 && echo "attached $(cat /Volumes/t/a)"'
try runner "3 of 3" 'n=0; for j in com.apple.securityd com.apple.trustd com.apple.bsd.dirhelper; do launchctl print system/$j > /dev/null && n=$((n + 1)); done; echo "$n of 3"; security list-keychains; ps ax -o comm= | sort | uniq -c | sort -rn | head -20'
rm -rf uvm-home uvm-src/.build
