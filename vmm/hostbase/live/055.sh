# macOS 26: uvm of master (0.0.11) with services-from-host.patch and macos-26.patch (vmm/hostbase/uvm): three kinds of services: with from: host. Four starts, no network.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
unset NET; rm -rf uvm-src uvm-home; mkdir -p uvm-home/cache; git init -q uvm-src; cd uvm-src
git fetch -q --depth 1 "https://github.com/$GITHUB_REPOSITORY" "$(sed -n "s/ services-from-host.patch//p" "$H/uvm/onto")" && git checkout -q FETCH_HEAD && git apply "$H/uvm/services-from-host.patch" && git apply "$H/uvm/macos-26.patch" || exit 1
W=$PWD B=$W/vmm/ci H=$W/vmm/hostbase; build || exit 1; cc -O2 -Wall -o "$B/uvm-start" "$W/vmm/tools/uvm-start.c"
( time swift build --product uvm ) 2>&1 | grep "error\|Build\|real" | tail -20; uvm=$PWD/.build/debug/uvm; [ -x "$uvm" ] || exit 1; cd ..
export UVM_VMM_CORE=$W/vmm/hv/build/uvm-vmm-core UVM_START=$B/uvm-start UVM_VMM_TREE=$W/vmm UVM_HOME=$PWD/uvm-home
beacon
uvm() { perl -e 'alarm 100; exec @ARGV' "$uvm" "$@"; }
check() { if eval "$2"; then echo "PASS: $1"; else echo "FAIL: $1"; fi; }
try() { local n=$1 want=$2 label=$3 i j t; mkdir -p "$n"; printf 'from: host\nservices: [%s]\nlayer: {name: z%s}\n' "$n" "${n%%-*}" > "$n/uvm.yaml"
  uvm build -t "local/$n" "$n" 2>&1 | grep "built\|rror"
  for i in 1; do uvm run -d --name "s$i" "local/$n" -- /bin/sh -c 'sleep 90' 2>&1 | tail -1 | cut -c1-100; uvm exec "s$i" -- /bin/sh -c '/usr/local/uvm/uvm-init launchd' 2>&1 | tail -2
    t=$(perl -MTime::HiRes=time -e 'print time'); for j in $(seq 60); do uvm exec "s$i" -- /bin/launchctl print "system/$label" > /dev/null 2>&1 && break; sleep 0.2; done
    perl -MTime::HiRes=time -e 'printf "%s there after %.1f s, ask %d\n", $ARGV[1], time - $ARGV[0], $ARGV[2]' "$t" "$label" "$j"
    out=$( (time uvm exec "s$i" -- /bin/sh -c "$4") 2>&1)
    echo "$out" | grep -v "^user\|^sys\|^$" | tail -16 | cut -c1-180; if grep -q "$want" <<< "$out"; then echo "PASS: $n $i"; else echo "FAIL: $n $i"; uvm exec "s$i" -- /bin/launchctl list 2>&1 | head -12; fi; uvm rm -f "s$i" 2>&1 | tail -1; done; }
mkdir -p share vols; echo from-the-mac > share/a; printf 'from: host\nlayer: {name: zvols}\n' > vols/uvm.yaml; uvm build -t local/vols vols 2>&1 | grep "built\|rror"
out=$(uvm run --rm --timing -v "$PWD/share:/src" -v "$PWD/share:/opt/ro:ro" local/vols -- /bin/sh -c 'cat /src/a /opt/ro/a; echo from-the-vm > /src/b; touch /opt/ro/no 2>&1; mount | grep virtio; sw_vers -productVersion' 2>&1); echo "$out" | tail -12 | cut -c1-180
check "-v at /src both ways, :ro at /opt/ro" '[ "$(cat share/b)" = from-the-vm ] && [ "$(grep -c from-the-mac <<< "$out")" = 2 ] && [ ! -e share/no ]'
try code-signing "good 0, changed 1" com.apple.trustd 'cd /private/var/tmp; codesign -v /bin/ls; a=$?; cp /bin/ls changed; perl -0pi -e "s/usage: ls/usage: sl/" changed; codesign -v changed; echo "good $a, changed $?"'
try runner "3 of 3" com.apple.trustd 'n=0; for j in com.apple.securityd com.apple.trustd com.apple.bsd.dirhelper; do launchctl print system/$j > /dev/null && n=$((n + 1)); done; echo "$n of 3"; security list-keychains; launchctl list'
try disk-images "attached fine" com.apple.diskarbitrationd 'cd /private/var/tmp; mkdir -p f; echo fine > f/a; hdiutil create -quiet -fs HFS+ -srcfolder f -volname t t.dmg; hdiutil attach -nobrowse t.dmg | tail -1; echo "attached $(cat /Volumes/t/a)"'
rm -rf uvm-home uvm-src/.build
