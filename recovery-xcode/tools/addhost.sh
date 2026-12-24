#!/bin/bash
# addhost.sh ROOT LIST: copy this Mac's files named in LIST into a recovery
# root, merging into folders that exist. Frameworks that macOS keeps in
# /Library/Apple go to /System/Library, because recovery's /Library is a
# memory disk; a link there keeps the old path working.
set -uo pipefail
root=$1 before=$(df -k "$1" | awk 'NR==2 {print $3}')
while IFS= read -r p; do
  [ -n "$p" ] || continue
  [ -e "$p" ] || { echo "not on this Mac: $p"; continue; }
  to=$root${p#/Library/Apple}
  [ -L "$to" ] && sudo rm "$to"
  sudo mkdir -p "$(dirname "$to")"
  if [ -L "$p" ]; then sudo cp -P "$p" "$to"; else sudo ditto "$p" "$to" 2>&1 | head -2; fi
  case $p in /Library/Apple/*)
    for data in "$root/System/Library/Templates/Data" "$root/System/Volumes/Data"; do
      [ -d "$data/Library" ] && sudo mkdir -p "$data$(dirname "$p")" && sudo ln -sfn "${p#/Library/Apple}" "$data$p"
    done ;;
  esac
done < "$2"
echo "added $(( ($(df -k "$root" | awk 'NR==2 {print $3}') - before) / 1024 )) MB"
