#!/bin/bash
set -euo pipefail
cd "$UVM_DATA"
mkdir -p Homebrew bin
tar -xf files/brew-*.tar.gz -C Homebrew --strip-components 1
vendor=Homebrew/Library/Homebrew/vendor
tar -xf files/portable-ruby-*.tar.gz -C "$vendor"
ln -sfn "$(ls "$vendor/portable-ruby" | grep -v current | head -1)" "$vendor/portable-ruby/current"
rm -rf files Homebrew/docs Homebrew/manpages Homebrew/Library/Homebrew/test
# Homebrew runs as root only inside containers, which it knows by a file in /. The base's root folder is read-only, so ours is elsewhere.
grep -rl '/\.dockerenv' Homebrew/Library/Homebrew --include='*.sh' --include='*.rb' | while read -r f; do
  sed 's#/\.dockerenv#/var/run/.dockerenv#g' "$f" > "$f.new" && cat "$f.new" > "$f" && rm "$f.new"
done
"$(dirname "${BASH_SOURCE[0]}")/../tools/use-libffi.sh" "$vendor"
cp setup.sh bin/homebrew-setup; rm setup.sh; chmod 755 bin/homebrew-setup
cat > env.sh <<'ENV'
export HOMEBREW_NO_AUTO_UPDATE=1 HOMEBREW_NO_ANALYTICS=1 HOMEBREW_NO_ENV_HINTS=1 HOMEBREW_NO_INSTALL_CLEANUP=1
export HOMEBREW_CACHE=${UVM_STATE:-/Volumes/uvmwork}/homebrew/cache HOMEBREW_LOGS=${UVM_STATE:-/Volumes/uvmwork}/homebrew/logs HOMEBREW_TEMP=${UVM_STATE:-/Volumes/uvmwork}/homebrew/tmp
[ ! -x /Volumes/git/bin/git ] || export HOMEBREW_GIT_PATH=/Volumes/git/bin/git
ENV
