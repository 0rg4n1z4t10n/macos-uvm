#!/bin/bash
# rbconfig.sh RUBY: gems with C parts call /usr/bin/install, which recovery lacks; let them take the one on PATH (the basics layer's).
set -euo pipefail
for f in "$1"/lib/ruby/*/*/rbconfig.rb; do
  chmod u+w "$f"
  sed 's#/usr/bin/install -c#/usr/bin/env install -c#g' "$f" > "$f.new" && cat "$f.new" > "$f" && rm "$f.new"
done
