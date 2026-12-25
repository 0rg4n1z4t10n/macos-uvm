# services: with from: host through uvm (its runner layers branch with vmm/hostbase/uvm/services-from-host.patch), each once Apple's launchd has taken over
# (kill -USR1 1), and a shared folder at /src. No network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
unset NET; rm -rf uvm-src uvm-home; mkdir -p uvm-home/cache; git init -q uvm-src; cd uvm-src
git fetch -q --depth 1 "https://github.com/$GITHUB_REPOSITORY" "$(cat "$H/uvm/onto")" && git checkout -q FETCH_HEAD && git apply "$H/uvm/services-from-host.patch" || exit 1
W=$PWD B=$W/vmm/ci H=$W/vmm/hostbase; build || exit 1; cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c"
echo "MAC $(system_profiler SPHardwareDataType | awk '/Hardware UUID/ {print $3}' | shasum | cut -c1-12) $(sw_vers -buildVersion) $(diskutil info / | awk '/Sealed/ {print "sealed: " $2}') $(stat -f 'made %SB' /System/Volumes/Data) $(uname -v | cut -c1-60)"
for f in full small; do CACHE=$OUT/uvm-home/cache/host "$H/hostbase.sh" recipe $f 2> /dev/null | sed "s/^/RECIPE /"; done
( time swift build --product uvm ) 2>&1 | grep "error\|Build\|real" | tail -20; uvm=$PWD/.build/debug/uvm; [ -x "$uvm" ] || exit 1; cd ..
uvm() { perl -e 'alarm 150; exec @ARGV' "$uvm" "$@"; }
export UVM_VMM_CORE=$W/vmm/hv/build/uvm-vmm-core UVM_START=$B/uvm-start UVM_VMM_TREE=$W/vmm UVM_HOME=$PWD/uvm-home
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fi; }
tidy() { grep -v "^user\|^sys\|^$" | tail -"$1" | cut -c1-200; }
image() { mkdir -p "image-$1"; printf 'from: host\n%blayer: {name: x%s}\n' "$2" "${1%%-*}" > "image-$1/uvm.yaml"; ( time "$uvm" build -t "local/$1" "image-$1" ) 2>&1 | grep --line-buffered -v "^user\|^sys\|^$" | cut -c1-200; }
try() { local n=$1 want=$2; image "$n" "services: [$n]\n"
  for i in 1 2; do out=$( (time uvm run --rm --timing "local/$n" -- /bin/sh -c "$3") 2>&1); echo "$out" | tidy 24; check "$n $i" 'grep -q "$want" <<< "$out"'; done; }

image plain ""; mkdir -p share; echo from-the-mac > share/a
( time uvm run --rm -v "$PWD/share:/src" local/plain -- /bin/sh -c 'cat /src/a; echo from-the-guest > /src/b; mount | grep src' ) 2>&1 | tee v.txt | tidy 10
check "-v at /src: both ways" 'grep -q from-the-mac v.txt && grep -q from-the-guest share/b'
on='kill -USR1 1; i=0; until [ -n "$(launchctl list 2> /dev/null | grep com.apple)" ] || [ $i = 60 ]; do i=$((i + 1)); sleep 0.5; done; sleep 2; echo "$i halves of a second"; launchctl list; '
try code-signing "good 0, changed 1" "$on"'cd /private/var/tmp; ps -p 1 -o comm=; codesign -v /bin/ls; a=$?; cp /bin/ls changed; perl -0pi -e "s/usage: ls/usage: sl/" changed; codesign -v changed; echo "good $a, changed $?"'
try disk-images "attached fine" "$on"'cd /private/var/tmp; mkdir f; echo fine > f/a; hdiutil create -quiet -fs HFS+ -srcfolder f -volname t t.dmg && hdiutil attach -nobrowse t.dmg | tail -1 && echo "attached $(cat /Volumes/t/a)"'
try runner "3 of 3" "$on"'n=0; for j in com.apple.securityd com.apple.trustd com.apple.bsd.dirhelper; do launchctl print system/$j > /dev/null && n=$((n + 1)); done; echo "$n of 3"; security list-keychains; ps ax -o comm= | sort | uniq -c | sort -rn | head -20'
rm -rf uvm-home uvm-src/.build
