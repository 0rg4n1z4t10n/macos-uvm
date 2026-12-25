# 052 again: the VM of uvm build (0.0.5) was still running. Why Java, the browsers and MacPorts stop.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
pgrep -fl uvm-vmm | cut -c1-300; sudo pkill -QUIT -f uvm-vmm; sleep 3; pgrep -fl uvm-vmm | cut -c1-200; ls ~/Library/Logs/*uvm* ~/.config/*uvm* "$HOME/Library/Application Support" 2> /dev/null | grep -i uvm
cc -O1 -w -arch x86_64 -mmacosx-version-min=11.0 -dynamiclib -o trace.dylib "$L/mac/probe/trace.c" && codesign -f -s - trace.dylib || exit 1
ls -la ./*.img | awk '{print $5, $9}' | tr '\n' ' '; echo
set -- basics node; for l in java firefox chrome playwright macports; do [ -s "$l.img" ] && set -- "$@" "$l"; done
start why "$@" || exit 1
uc put trace.dylib /Volumes/uvmwork/trace.dylib
vm() { uc exec --timeout 150 -w /Volumes/uvmwork -- /bin/bash -c "export HOME=/Volumes/uvmwork T=/Volumes/uvmwork/trace.dylib; for e in /Volumes/*/env.sh; do . \$e; done; mkdir -p s p; cd s; $1" 2>&1 | cut -c1-${2:-400} | head -${3:-90}; }
echo "=== java"; sed -n "/^cat > Draw.java/,/^JAVA/p" "$L/java/test.sh" > draw.sh; uc put draw.sh /Volumes/uvmwork/draw.sh
vm '. ../draw.sh; java -Djava.awt.headless=true Draw.java > out.txt 2>&1; head -20 out.txt; sed -n "/^# Problematic/,/^Registers/p" hs_err*.log | head -70'
echo "=== firefox"; vm 'echo "<h1>42</h1>" > page.html; rm -f t.txt; DYLD_INSERT_LIBRARIES=$T TRACE=$PWD/t.txt DYLD_FALLBACK_FRAMEWORK_PATH=/Volumes/firefox/stubs DYLD_FALLBACK_LIBRARY_PATH=/Volumes/firefox/stubs:/usr/lib perl -e "alarm 60; exec @ARGV" /Volumes/firefox/Firefox.app/Contents/MacOS/firefox --headless --no-remote --profile "$HOME/p" --screenshot "$PWD/a.png" "file://$PWD/page.html"; cat t.txt'
echo "=== chrome"; vm 'chrome --version' 3000 12
echo "=== playwright chromium"; vm 'rm -f t.txt; d=$(ls -d /Volumes/playwright/browsers/chromium*/*/); n=$(ls /Volumes/playwright/stubs | grep chromium); DYLD_INSERT_LIBRARIES=$T TRACE=$PWD/t.txt DYLD_FALLBACK_FRAMEWORK_PATH=/Volumes/playwright/stubs/$n DYLD_FALLBACK_LIBRARY_PATH=/Volumes/playwright/stubs/$n:/usr/lib perl -e "alarm 40; exec @ARGV" ${d}chrome-headless-shell.real --no-sandbox --disable-gpu --user-data-dir=$HOME/c --dump-dom "data:text/html,<p>42</p>"; cat t.txt'
echo "=== playwright webkit"; vm 'cat /Volumes/playwright/browsers/webkit*/pw_run.sh; rm -f t.txt; DYLD_INSERT_LIBRARIES=$T TRACE=$PWD/t.txt perl -e "alarm 30; exec @ARGV" /Volumes/playwright/browsers/webkit*/pw_run.sh --headless --inspector-pipe < /dev/null 3< /dev/null 4> /dev/null; cat t.txt'
echo "=== macports"; vm 'macports-setup; port -d sync 2>&1 | tail -25'
stop
