# Where Chrome stands when it ends itself after its first two seconds, and what Playwright's WebKit waits for.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare
cc -dynamiclib -arch x86_64 -mmacosx-version-min=13.0 -o trace.dylib "$L/mac/probe/trace.c" && codesign -f -s - trace.dylib
serve why apps basics node playwright chrome || exit 1
uc put trace.dylib /Volumes/uvmwork/trace.dylib
inside 'echo "<h1>42</h1>" > page.html; rm -f t.txt; TRACE=$PWD/t.txt DYLD_INSERT_LIBRARIES=/Volumes/uvmwork/trace.dylib $W 30 chrome --headless=new --no-sandbox --disable-gpu --no-first-run --disable-breakpad --disable-crash-reporter --user-data-dir=$PWD/p --screenshot=$PWD/a.png file://$PWD/page.html > c.txt 2>&1; echo "status $?"; ls -la a.png; grep -v "network_config\|LC_LOAD\|notification center\|CVDisplay" c.txt | tail -12; head -90 t.txt'
inside 'echo "const p = require(\"playwright\"); p.webkit.launch().then(b => b.newPage()).then(g => g.setContent(\"<p>1</p>\")).then(() => { console.log(\"done\"); process.exit(0); });" > w.js
DEBUG="pw:browser*,pw:protocol" node w.js 2>&1 | cut -c1-500 & sleep 25
ps -axo pid,stat,time,command | grep -i "playwright\|webkit" | grep -v "grep\|node w.js" | cut -c1-220 | tee ps.txt
for p in $(grep "MacOS/" ps.txt | awk "{print \$1}"); do echo "-- $p"; perl -e "alarm 90; exec @ARGV" sample $p 1 -mayDie -file /tmp/s > /tmp/e 2>&1; tail -2 /tmp/e; awk "/^Call graph/ {on = 1} /^Total number/ {on = 0} on" /tmp/s | cut -c1-170 | head -75; done
launchctl print system | grep -i "webkit\|playwright" | head; ls /Library/Logs/DiagnosticReports' 260
stop
