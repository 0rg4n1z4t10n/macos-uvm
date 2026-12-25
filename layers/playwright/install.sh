#!/bin/bash
# The browsers go where Playwright's own installer would put them, so that it finds them.
set -euo pipefail
cd "$UVM_DATA"
mkdir -p node_modules browsers bin
for n in playwright playwright-core; do mkdir -p node_modules/$n; tar -xf files/$n-[0-9]*.tgz -C node_modules/$n --strip-components 1; done
for f in files/*.zip; do
  n=$(basename "$f" .zip); mkdir -p "browsers/$n"; unzip -q "$f" -d "browsers/$n"; : > "browsers/$n/INSTALLATION_COMPLETE"
done
rm -rf files
printf '#!/bin/bash\nexec node /Volumes/playwright/node_modules/playwright/cli.js "$@"\n' > bin/playwright; chmod 755 bin/playwright
echo 'export PLAYWRIGHT_BROWSERS_PATH=/Volumes/playwright/browsers NODE_PATH=/Volumes/playwright/node_modules PLAYWRIGHT_SKIP_BROWSER_GC=1' > env.sh
