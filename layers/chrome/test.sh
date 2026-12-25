#!/bin/bash
. "$(dirname "$0")/../tools/lib.sh"
export HOME=$work
command -v chrome > /dev/null || chrome() { google-chrome "$@"; }
export -f chrome 2> /dev/null
o="--headless=new --no-sandbox --disable-gpu --no-first-run --user-data-dir=$work/p"
echo '<title>t</title><h1 id=h></h1><script>h.textContent = 6 * 7</script>' > page.html
check version bash -c 'chrome --version'
LIMIT=180 check script bash -c "chrome $o --dump-dom file://$PWD/page.html | grep '>42<'"
LIMIT=180 check screenshot bash -c "chrome $o --window-size=400,300 --screenshot=$PWD/shot.png file://$PWD/page.html; [ \$(wc -c < shot.png) -gt 1000 ]"
[ "${NET:-1}" = 1 ] && LIMIT=180 check https bash -c "chrome $o --dump-dom https://example.com | grep -i 'example domain'"
finish
