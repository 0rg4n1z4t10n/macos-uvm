#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
export HOME=$work MOZ_HEADLESS=1
echo '<title>t</title><body style="background:#00f"><h1 id=h></h1><script>h.textContent = 6 * 7</script>' > page.html
mkdir p
check version firefox --version
LIMIT=180 check screenshot bash -c 'firefox --headless --no-remote --profile "$PWD/p" --window-size 400,300 --screenshot "$PWD/shot.png" "file://$PWD/page.html"; [ $(wc -c < shot.png) -gt 1000 ]'
[ "${NET:-1}" = 1 ] && LIMIT=180 check https bash -c 'firefox --headless --no-remote --profile "$PWD/p" --screenshot "$PWD/web.png" https://example.com; [ $(wc -c < web.png) -gt 1000 ]'
finish
