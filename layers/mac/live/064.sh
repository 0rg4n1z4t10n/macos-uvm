# The browsers with the services that apps register with. What takes too long says where it stands.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare
serve apps apps basics node playwright firefox chrome || exit 1
inside 'sysctl kern.osproductversion; launchctl print system 2>&1 | head -5
cat > page.js <<J
const p = require("playwright"); const k = process.argv[2];
(async () => { const b = await p[k].launch(); const g = await b.newPage(); await g.setContent("<button onclick=\"h.textContent=6*7\">go</button><p id=h>0</p>"); await g.click("button"); console.log(k, await g.textContent("#h"), (await g.screenshot()).length); await b.close(); })().catch(e => { console.log(String(e).slice(0, 1500)); process.exit(1); });
J
for k in firefox chromium; do echo "=== playwright $k"; $W 45 node page.js $k; done'
inside 'echo "=== chrome version"; $W 30 chrome --version; echo "=== chrome page"; echo "<h1 id=h></h1><script>h.textContent = 6 * 7</script>" > page.html; $W 60 chrome --headless=new --no-sandbox --disable-gpu --no-first-run --user-data-dir=$PWD/p --dump-dom file://$PWD/page.html' 160
inside 'echo "=== firefox"; mkdir f; $W 60 firefox --headless --no-remote --profile $PWD/f --screenshot $PWD/a.png file://$PWD/page.html; echo "status $?"; ls -la a.png; dmesg | grep -v "^$" | tail -8' 220
inside 'echo "=== playwright webkit"; $W 30 node page.js webkit; dmesg | tail -8; ls /Library/Logs/DiagnosticReports $HOME/Library/Logs/DiagnosticReports 2> /dev/null; launchctl list | tr "\n" ";"' 260
stop
