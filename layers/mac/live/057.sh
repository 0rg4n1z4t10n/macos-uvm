# Chrome, its programs signed again so that they take our stand-ins, and MacPorts.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
start chrome basics chrome macports || exit 1
for f in trace.dylib uvm-session; do uc put $f /Volumes/uvmwork/$f; done; uc exec --timeout 20 -- /bin/chmod 755 /Volumes/uvmwork/uvm-session
vm() { uc exec --timeout 240 -w /Volumes/uvmwork -- /bin/bash -c "export HOME=/Volumes/uvmwork T=/Volumes/uvmwork/trace.dylib S=/Volumes/uvmwork/uvm-session; for e in /Volumes/*/env.sh; do . \$e; done; mkdir -p s; cd s; $1" 2>&1 | cut -c1-500 | head -90; }
echo "=== macports"; vm 'perl -e "alarm 60; exec @ARGV" /Volumes/macports/bin/macports-setup; perl -e "alarm 200; exec @ARGV" /opt/local/bin/port -v sync < /dev/null 2>&1 | grep -v "^x " | tail -8; time /opt/local/bin/port -N -b install jq < /dev/null 2>&1 | tail; /opt/local/bin/jq -n 1+1'
echo "=== chrome"; vm 'time cp -R /Volumes/chrome/GoogleChrome.app ../gc.app; a=../gc.app/Contents; find $a -path "*MacOS/*" -type f -perm -100 | while read -r f; do cat "$f" > x && codesign -f -s - x 2>&1 | grep -v replacing; cat x > "$f"; echo "signed ${f##*/}"; done'
vm 'export DYLD_FALLBACK_FRAMEWORK_PATH=/Volumes/chrome/stubs DYLD_FALLBACK_LIBRARY_PATH=/Volumes/chrome/stubs:/usr/lib DYLD_INSERT_LIBRARIES=$T TRACE=$PWD/t.txt; c="../gc.app/Contents/MacOS/Google Chrome"; perl -e "alarm 60; exec @ARGV" "$c" --version; echo "status $?"; perl -e "alarm 60; exec @ARGV" $S "$c" --headless=new --no-sandbox --disable-gpu --no-first-run --user-data-dir=$HOME/gc --dump-dom "data:text/html,<p>42</p>" 2>&1 | tail -15; cat t.txt'
stop
