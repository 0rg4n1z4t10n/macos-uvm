#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
cat > page.js <<'JS'
const p = require('playwright');
(async () => {
  const kind = process.argv[2], b = await p[kind].launch({ headless: true });
  const page = await b.newPage({ viewport: { width: 400, height: 300 } });
  await page.setContent('<h1 id=h>0</h1><button onclick="h.textContent=6*7">go</button><canvas id=c></canvas>');
  await page.click('button');
  const text = await page.textContent('#h'), shot = await page.screenshot({ path: kind + '.png' });
  await b.close();
  console.log(text, shot.length > 1000);
})().catch(e => { console.error(String(e).slice(0, 3000)); process.exit(1); });
JS
for b in chromium firefox webkit; do LIMIT=180 same $b "42 true" node page.js $b; done
finish
