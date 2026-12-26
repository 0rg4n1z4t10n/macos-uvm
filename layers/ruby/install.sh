#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
mkdir t; tar -xf files/ruby-*.tar.gz -C t
bin=$(find t -path '*/bin/ruby' | head -1)
mv "$(dirname "$(dirname "$bin")")" ruby
"${RBCONFIG:-$(dirname "${BASH_SOURCE[0]}")/../tools/rbconfig.sh}" ruby
"${LIBFFI:-$(dirname "${BASH_SOURCE[0]}")/../tools/use-libffi.sh}" ruby
rm -rf t files ruby/share/doc ruby/share/ri
cat > env.sh <<'ENV'
export GEM_HOME=${UVM_STATE:-/Volumes/uvmwork}/gems BUNDLE_USER_HOME=${UVM_STATE:-/Volumes/uvmwork}/bundle
export PATH=$GEM_HOME/bin:$PATH
ENV
