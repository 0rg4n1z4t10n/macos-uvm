# WebKit beside a window server.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare
serve windows windows basics node playwright || exit 1
inside 'cat > page.js <<J
const p = require("playwright"); const k = process.argv[2];
(async () => { const b = await p[k].launch(); const g = await b.newPage(); await g.setContent("<button onclick=\"h.textContent=6*7\">go</button><p id=h>0</p>"); await g.click("button"); console.log(k, await g.textContent("#h"), (await g.screenshot()).length); await b.close(); })().catch(e => { console.log(String(e).slice(0, 1500)); process.exit(1); });
J
ps -axo pid,time,command | grep -v "\[" | cut -c1-150; $W 60 node page.js webkit; dmesg | tail -8; launchctl list | tr "\n" ";"; ls /Library/Logs/DiagnosticReports 2> /dev/null' 260
stop
