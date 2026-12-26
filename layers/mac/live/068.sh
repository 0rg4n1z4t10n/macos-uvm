# The browsers' own tests with the services for apps, and what Playwright's WebKit says and waits for.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare basics node playwright firefox chrome || exit 1
NOTEST=1 round make basics node playwright firefox chrome
serve apps apps basics node playwright firefox chrome || exit 1
inside 'ps -axo rss,command | sort -rn | head -14; memory_pressure -Q 2>&1 | tail -1; du -sh /Volumes/svc'
for l in playwright chrome firefox; do test_layer $l "with apps"; done
inside 'echo "const p = require(\"playwright\"); p.webkit.launch().then(b => b.newPage()).then(g => g.setContent(\"<p>1</p>\")).then(() => { console.log(\"done\"); process.exit(0); });" > w.js
DEBUG="pw:browser*,pw:protocol" node w.js 2>&1 | cut -c1-600 & sleep 25
for p in $(pgrep -f "Playwright --inspector-pipe|WebKit"); do ps -o pid,stat,time,command -p $p | tail -1 | cut -c1-200; perl -e "alarm 90; exec @ARGV" sample $p 1 -mayDie -file /tmp/s > /dev/null 2>&1; awk "/^Call graph/ {on = 1} /^Total number/ {on = 0} on" /tmp/s | cut -c1-170 | head -70; done
launchctl print system | sed -n "/unmanaged\|endpoints/,/}/p" | head -40; ls /Library/Logs/DiagnosticReports' 300
stop
summary
