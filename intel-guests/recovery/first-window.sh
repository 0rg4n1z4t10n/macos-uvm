#!/bin/bash
# first-window.sh VERSION: which programs bring up the first window of an Intel recovery and what they ask for, by the names and messages in them. On Linux; runs and keeps nothing of Apple's.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
cd "$work"
"$here/fetch.sh" "$1" base.dmg && dmg2img -s base.dmg base.img && rm base.dmg
7z l base.img | tail -20 | cut -c1-120
7z x -y -oparts base.img > /dev/null || true; rm base.img; ls -lh parts
volume=$(find parts -type f -size +500M | head -1)
[ -z "$volume" ] || { 7z x -y -osystem "$volume" > /dev/null 2>&1 || true; }
root=$(find . -type d -path '*System/Installation' | head -1); root=${root%/System/Installation}
echo "== root: $root"; ls "$root" "$root/System/Installation" "$root/System/Installation/CDIS" 2> /dev/null | cut -c1-100
echo "== lines about the first window in the start scripts"
grep -nE 'Chooser|prev-lang|nvram|Utilities|LAUNCH|progress' "$root"/etc/rc.* "$root"/private/etc/rc.* 2> /dev/null | cut -c1-220 | sort -u | head -60
for p in $(find "$root/System/Installation" -type f -path '*MacOS/*' | tr ' ' '?'); do
  echo "== $(basename "$p")"
  strings -n 6 "$p" | grep -iE 'bluetooth|BT host|prev-lang|LCA|unambiguous|hw\.model|MacBook|keyboard|mouse|bridgeOS|no-?hid|TRBX|language hint|boot-args|recovery' | sort -u | cut -c1-200 | head -90
done
