#!/bin/bash
# Fetch what .github/workflows/vmm-bins.yml built for this checkout's
# vmm/firmware and vmm/opencore into $OUT/bins, waiting for it if need be.
# Usage: get-bins.sh; then FW=$OUT/bins and OSXKVM=$OUT/bins/oc.
set -uo pipefail
root=${GITHUB_WORKSPACE:-$(cd "$(dirname "$0")/../.." && pwd)}
name=bins-$(git -C "$root" rev-parse HEAD:vmm/firmware | cut -c1-12)-$(git -C "$root" rev-parse HEAD:vmm/opencore | cut -c1-12)
[ "$(cat "$OUT/bins.name" 2>/dev/null)" = "$name" ] && exit 0
for i in $(seq 90); do
  rm -rf "$OUT/bins.new"
  if perl -e 'alarm 60; exec @ARGV' git clone -q --depth 1 -b "vmm-logs/$name" "https://github.com/$GITHUB_REPOSITORY" "$OUT/bins.new" 2>/dev/null; then
    rm -rf "$OUT/bins"; mv "$OUT/bins.new" "$OUT/bins"; echo "$name" > "$OUT/bins.name"; echo "$name"; exit 0
  fi
  sleep 20
done
echo "no branch vmm-logs/$name"; exit 1
