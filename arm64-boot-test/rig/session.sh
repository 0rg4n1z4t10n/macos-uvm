#!/bin/bash
# Repeats rig/check.sh for each new commit on this branch, so that one Mac job serves several tries. Ends when rig/runs says
# "stop", 4 minutes after a try with no new commit, or 45 minutes after the start. Output goes to vmm-logs/<run>-arm64-boot.
set -uo pipefail
root=$GITHUB_WORKSPACE; token=$GITHUB_TOKEN; unset GITHUB_TOKEN
out=$(mktemp -d); n=0
cd "$root"
publish() {
  local t; t=$(mktemp -d); cp -R "$out/." "$t/"
  ( cd "$t" && git init -q && git add -A && git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -qm "try $n" &&
    git push -qf "https://x-access-token:$token@github.com/$GITHUB_REPOSITORY" "HEAD:refs/heads/vmm-logs/$GITHUB_RUN_ID-arm64-boot" ) > /dev/null 2>&1
}
command -v qemu-system-aarch64 > /dev/null || brew install --quiet qemu 2>&1 | tail -2
while :; do
  n=$((n + 1)); began=$SECONDS
  { git log -1 --format='%h %s'
    arm64-boot-test/build.sh $([ "$(uname -m)" = arm64 ] || echo tool) 2>&1 && SECONDS_EACH=${SECONDS_EACH:-100} arm64-boot-test/rig/check.sh 2>&1
    echo "[try $n took $((SECONDS - began)) s]"; } > "$out/$(printf %02d $n).txt"
  publish
  waited=$SECONDS old=$(git rev-parse HEAD)
  while :; do
    ((SECONDS > 2700 || SECONDS - waited > 240)) && exit 0
    git fetch -q --depth 1 origin "$GITHUB_REF_NAME" && [ "$(git rev-parse FETCH_HEAD)" != "$old" ] && break
    sleep 4
  done
  git checkout -qf FETCH_HEAD
  [ "$(head -1 arm64-boot-test/rig/runs)" = stop ] && exit 0
done
