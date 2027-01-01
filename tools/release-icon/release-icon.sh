#!/bin/bash
# release-icon.sh RECOVERY OUT.icns: macOS's own icon out of a recovery system that is on this computer already, BaseSystem.dmg or a folder where it's mounted. Ends with 1 and writes nothing when there is none.
set -euo pipefail
from=$1 out=$2 at=
if [ -f "$from" ]; then
  at=$(mktemp -d)
  trap 'hdiutil detach -quiet "$at" || hdiutil detach -quiet -force "$at"; rmdir "$at"' EXIT
  hdiutil attach -quiet -nobrowse -noverify -noautofsck -readonly -mountpoint "$at" "$from"
  from=$at
fi
for name in ProductPageIcon InstallAssistant; do
  for icon in "$from"/Install\ *.app/Contents/Resources/$name.icns; do
    [ -f "$icon" ] && [ "$(head -c 4 "$icon")" = icns ] || continue
    cp "$icon" "$out.new"; chmod 644 "$out.new"; mv "$out.new" "$out"
    exit 0
  done
done
echo "release-icon.sh: no icon in $1" >&2
exit 1
