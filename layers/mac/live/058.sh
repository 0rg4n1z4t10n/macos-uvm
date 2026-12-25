# Firefox and WebKit with Apple's services that an app registers with, as a layer on top of the certificate services. WindowServer last.
. "$GITHUB_WORKSPACE/layers/mac/rounds.sh"; prepare node || exit 1
sudo chown -R "$(id -u)" "$S/services"
printf '{"why": "programs that register as apps: Firefox, WebKit", "needs": ["runner"], "jobs": ["com.apple.coreservices.launchservicesd", "com.apple.coreservicesd", "com.apple.lsd", "com.apple.cfprefsd.xpc.daemon", "com.apple.distnoted.xpc.daemon", "com.apple.notifyd"]}\n' > "$S/services/apps.json"
printf '{"why": "programs with windows", "needs": ["apps"], "jobs": ["com.apple.WindowServer"]}\n' > "$S/services/windows.json"
FF='DYLD_FALLBACK_FRAMEWORK_PATH=/Volumes/firefox/stubs DYLD_FALLBACK_LIBRARY_PATH=/Volumes/firefox/stubs:/usr/lib'
vm() { uc exec --timeout 200 -w /Volumes/uvmwork -- /bin/bash -c "export HOME=/Volumes/uvmwork T=/Volumes/uvmwork/trace.dylib S=/Volumes/uvmwork/uvm-session; for e in /Volumes/*/env.sh; do . \$e; done; mkdir -p s p; cd s; $1" 2>&1 | cut -c1-420 | head -${2:-60}; }
for r in apps windows; do
  rm -rf svc svc.img svc.dmg; services $r || continue
  start "$r" basics node firefox playwright svc || { stop; continue; }
  for f in trace.dylib uvm-session; do uc put $f /Volumes/uvmwork/$f; done; uc exec --timeout 20 -- /bin/chmod 755 /Volumes/uvmwork/uvm-session
  launchd; sleep 3
  echo "=== $r: node"; vm 'unset NODE_OPTIONS; node -e "process.title=\"abc\"; console.log(process.title)"; echo "status $?"'
  echo "=== $r: firefox"; vm "echo '<h1>42</h1>' > page.html; rm -f t.txt; TRACE=\$PWD/t.txt DYLD_INSERT_LIBRARIES=\$T $FF perl -e 'alarm 90; exec @ARGV' \$S /Volumes/firefox/Firefox.app/Contents/MacOS/firefox --headless --no-remote --profile \$HOME/p --screenshot \$PWD/a.png file://\$PWD/page.html; echo \"status \$?\"; ls -la a.png; head -30 t.txt"
  echo "=== $r: webkit"; vm 'rm -f t.txt; DYLD_INSERT_LIBRARIES=$T TRACE=$PWD/t.txt perl -e "alarm 15; exec @ARGV" $S /Volumes/playwright/browsers/webkit*/pw_run.sh --headless --inspector-pipe < /dev/null 3< /dev/null 4> /dev/null; echo "status $?"; head -30 t.txt'
  echo "=== $r: playwright"; vm 'cat > page.js <<J
const p = require("playwright"); const k = process.argv[2];
(async () => { const b = await p[k].launch(); const g = await b.newPage(); await g.setContent("<button onclick=\"h.textContent=6*7\">go</button><p id=h>0</p>"); await g.click("button"); console.log(k, await g.textContent("#h"), (await g.screenshot()).length); await b.close(); })().catch(e => { console.log(String(e).slice(0, 500)); process.exit(1); });
J
for k in firefox webkit; do perl -e "alarm 60; exec @ARGV" $S node page.js $k; done'
  uc exec --timeout 20 -- /bin/bash -c 'launchctl list | tr "\n" ";"; ls /Library/Logs/DiagnosticReports 2> /dev/null' | cut -c1-900
  stop
done
