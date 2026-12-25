# With a security session of their own: node's title, Firefox, WebKit, Chromium. Chrome signed again. How to measure glyphs.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare || exit 1
cc -O1 -w -arch x86_64 -mmacosx-version-min=11.0 -dynamiclib -o trace.dylib "$L/mac/probe/trace.c" && codesign -f -s - trace.dylib || exit 1
cc -O1 -arch x86_64 -mmacosx-version-min=11.0 -o uvm-session "$L/basics/session.c" -lbsm && cc -O1 -w -arch x86_64 -mmacosx-version-min=11.0 -o boxes "$L/mac/probe/boxes.c" -framework CoreFoundation -framework CoreGraphics -framework CoreText || exit 1
ls -la ./*.img | awk '{print $5, $9}' | tr '\n' ' '; echo
set -- basics node; for l in java firefox chrome playwright macports; do [ -s "$l.img" ] && set -- "$@" "$l"; done
start why "$@" || exit 1
for f in trace.dylib uvm-session boxes; do uc put $f /Volumes/uvmwork/$f; done; uc exec --timeout 20 -- /bin/chmod 755 /Volumes/uvmwork/uvm-session /Volumes/uvmwork/boxes
vm() { uc exec --timeout 150 -w /Volumes/uvmwork -- /bin/bash -c "export HOME=/Volumes/uvmwork T=/Volumes/uvmwork/trace.dylib S=/Volumes/uvmwork/uvm-session; for e in /Volumes/*/env.sh; do . \$e; done; mkdir -p s p; cd s; $1" 2>&1 | cut -c1-${2:-400} | head -${3:-90}; }
FF='DYLD_FALLBACK_FRAMEWORK_PATH=/Volumes/firefox/stubs DYLD_FALLBACK_LIBRARY_PATH=/Volumes/firefox/stubs:/usr/lib'
echo "=== glyphs"; vm '../boxes; echo "status $?"; ../boxes 1; echo "status $?"'
echo "=== java"; sed -n "/^cat > Draw.java/,/^JAVA/p" "$L/java/test.sh" > draw.sh; uc put draw.sh /Volumes/uvmwork/draw.sh
vm '. ../draw.sh; java -Djava.awt.headless=true Draw.java > out.txt 2>&1; grep -A3 "^siginfo" hs_err*.log; sed -n "/^Registers/,/^Top of Stack/p" hs_err*.log | head -24; grep -A4 "^Instructions" hs_err*.log'
echo "=== node"; vm 'unset NODE_OPTIONS; node -e "process.title=\"abc\"; console.log(process.title)"; echo "status $?"; $S node -e "process.title=\"abc\"; console.log(process.title)"; echo "with a session: status $?"'
echo "=== firefox"; vm "echo '<h1>42</h1>' > page.html; rm -f t.txt; TRACE=\$PWD/t.txt DYLD_INSERT_LIBRARIES=\$T $FF perl -e 'alarm 60; exec @ARGV' \$S /Volumes/firefox/Firefox.app/Contents/MacOS/firefox --headless --no-remote --profile \$HOME/p --screenshot \$PWD/a.png file://\$PWD/page.html; echo \"status \$?\"; ls -la a.png; cat t.txt"
echo "=== webkit"; vm 'rm -f t.txt; DYLD_INSERT_LIBRARIES=$T TRACE=$PWD/t.txt perl -e "alarm 15; exec @ARGV" $S /Volumes/playwright/browsers/webkit*/pw_run.sh --headless --inspector-pipe < /dev/null 3< /dev/null 4> /dev/null; echo "status $?"; cat t.txt'
echo "=== playwright, all with a session"; vm 'cat > page.js <<J
const p = require("playwright"); const k = process.argv[2];
(async () => { const b = await p[k].launch(); const g = await b.newPage(); await g.setContent("<button onclick=\"h.textContent=6*7\">go</button><p id=h>0</p>"); await g.click("button"); console.log(k, await g.textContent("#h"), (await g.screenshot()).length); await b.close(); })().catch(e => { console.log(String(e).slice(0, 700)); process.exit(1); });
J
for k in firefox webkit chromium; do perl -e "alarm 60; exec @ARGV" $S node page.js $k; done'
echo "=== chromium by its own name"; vm 'd=$(ls -d /Volumes/playwright/browsers/chromium*/*/); n=$(ls /Volumes/playwright/stubs | grep chromium); mkdir -p own; for f in ${d}*; do ln -sf "$f" own/; done; rm -f own/chrome-headless-shell own/*.real t.txt; cp ${d}chrome-headless-shell.real own/chrome-headless-shell; DYLD_INSERT_LIBRARIES=$T TRACE=$PWD/t.txt DYLD_FALLBACK_FRAMEWORK_PATH=/Volumes/playwright/stubs/$n perl -e "alarm 30; exec @ARGV" $S own/chrome-headless-shell --no-sandbox --disable-gpu --enable-logging=stderr --v=1 --user-data-dir=$HOME/c --dump-dom "data:text/html,<p>42</p>"; echo "status $?"; cat t.txt'
echo "=== chrome signed again"; vm 'cp -R /Volumes/chrome/GoogleChrome.app ../gc.app; a=../gc.app/Contents; find $a -path "*MacOS/*" -type f -perm -100 | while read -r f; do cp "$f" x && codesign -f -s - x 2>&1 | grep -v replacing; cat x > "$f"; done; rm -f t.txt; export DYLD_FALLBACK_FRAMEWORK_PATH=/Volumes/chrome/stubs DYLD_FALLBACK_LIBRARY_PATH=/Volumes/chrome/stubs:/usr/lib DYLD_INSERT_LIBRARIES=$T TRACE=$PWD/t.txt; "$a/MacOS/Google Chrome" --version; echo "status $?"; perl -e "alarm 60; exec @ARGV" $S "$a/MacOS/Google Chrome" --headless=new --no-sandbox --disable-gpu --no-first-run --user-data-dir=$HOME/gc --dump-dom "data:text/html,<p>42</p>" 2>&1 | tail -15; cat t.txt'
echo "=== macports"; vm 'perl -e "alarm 60; exec @ARGV" /Volumes/macports/bin/macports-setup; perl -e "alarm 90; exec @ARGV" /opt/local/bin/port -d sync < /dev/null 2>&1 | tail -25'
stop
