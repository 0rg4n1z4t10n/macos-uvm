#!/bin/bash
# The browsers go where Playwright's own installer would put them, so that it finds them.
set -euo pipefail
cd "$UVM_DATA"
mkdir -p node_modules browsers bin
for n in playwright playwright-core; do mkdir -p node_modules/$n; tar -xf files/$n-[0-9]*.tgz -C node_modules/$n --strip-components 1; done
for f in files/*.zip; do
  n=$(basename "$f" .zip); mkdir -p "browsers/$n"; unzip -q "$f" -d "browsers/$n"; : > "browsers/$n/INSTALLATION_COMPLETE"
done
if [ -f files/stubs.tar ]; then
  tar -xf files/stubs.tar
  say() { printf 'export DYLD_FALLBACK_FRAMEWORK_PATH=/Volumes/playwright/stubs/%s DYLD_FALLBACK_LIBRARY_PATH=/Volumes/playwright/stubs/%s:/usr/lib\n' "$1" "$1"; }
  for p in browsers/chromium*/*/chrome-headless-shell browsers/firefox*/*/*.app/Contents/MacOS/firefox; do
    [ -f "$p" ] || continue
    n=${p#browsers/}; mv "$p" "$p.real"
    { echo '#!/bin/bash'; say "${n%%/*}"; echo 'exec "$0.real" "$@"'; } > "$p"; chmod 755 "$p"
  done
  for p in browsers/webkit*/pw_run.sh; do n=${p#browsers/}; { head -1 "$p"; say "${n%%/*}"; tail -n +2 "$p"; } > pw; cat pw > "$p"; rm pw; done
fi
rm -rf files
printf '#!/bin/bash\nexec node /Volumes/playwright/node_modules/playwright/cli.js "$@"\n' > bin/playwright; chmod 755 bin/playwright
echo 'export PLAYWRIGHT_BROWSERS_PATH=/Volumes/playwright/browsers NODE_PATH=/Volumes/playwright/node_modules PLAYWRIGHT_SKIP_BROWSER_GC=1' > env.sh
