#!/bin/bash
# tools-layer.sh DIR: tools that jobs would otherwise download and add to the runner's tool cache, in DIR/uvm-tool-cache,
# laid out as @actions/tool-cache expects (examples/runner-recovery-node). runner-env.sh points RUNNER_TOOL_CACHE there.
#   NODE_VERSIONS   exact Node.js versions, such as "22.24.0 20.20.2"
set -euo pipefail
dir=$1 cache=$1/uvm-tool-cache
mkdir -p "$cache"
for v in ${NODE_VERSIONS:-}; do
  t=$(mktemp -d) f=node-v$v-darwin-x64.tar.gz
  curl -fsSL --retry 5 -o "$t/$f" "https://nodejs.org/dist/v$v/$f"
  curl -fsSL --retry 5 -o "$t/sums" "https://nodejs.org/dist/v$v/SHASUMS256.txt"
  want=$(awk -v f="$f" '$2 == f {print $1}' "$t/sums")
  sum=$( { /usr/local/uvm/uvm-init sha256 "$t/$f" || openssl dgst -sha256 -r "$t/$f" || shasum -a 256 "$t/$f" || sha256sum "$t/$f"; } 2> /dev/null | cut -c1-64)
  printf '%s' "$sum" | grep -qE '^[0-9a-f]{64}$' || { echo "tools-layer: no way to check a SHA-256 here (uvm-init, openssl, shasum or sha256sum)" >&2; exit 1; }
  [ -n "$want" ] && [ "$sum" = "$want" ] || { echo "tools-layer: checksum mismatch for $f" >&2; exit 1; }
  rm -rf "$cache/node/$v/x64"; mkdir -p "$cache/node/$v/x64"
  tar -xzf "$t/$f" -C "$cache/node/$v/x64" --strip-components 1
  touch "$cache/node/$v/x64.complete"; rm -rf "$t"
  echo "tools-layer: node $v"
done
