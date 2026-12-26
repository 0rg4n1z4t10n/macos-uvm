#!/bin/bash
# Repeats rig/check.sh for each new commit on this branch, so that one Mac job serves several tries. Ends when rig/runs says
# "stop", 4 minutes after a try with no new commit, or 45 minutes after the start. Output goes to vmm-logs/<run>-arm64-boot
# every 30 seconds, and a try's file ends with a line "[try N took S s]".
set -uo pipefail
main() {
root=$GITHUB_WORKSPACE; token=$GITHUB_TOKEN; unset GITHUB_TOKEN
out=$(mktemp -d); n=0
cd "$root"
publish() {
  local t; t=$(mktemp -d); cp -R "$out/." "$t/"
  ( cd "$t" && git init -q && git add -A && git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -qm "try $n" &&
    git push -qf "https://x-access-token:$token@github.com/$GITHUB_REPOSITORY" "HEAD:refs/heads/vmm-logs/$GITHUB_RUN_ID-arm64-boot" ) > /dev/null 2>&1
  rm -rf "$t"
}
try() {
  git log -1 --format='%h %s'
  if [ "$(uname -m)" = arm64 ]; then
    command -v qemu-system-aarch64 > /dev/null || brew install --quiet qemu 2>&1 | tail -3
  else
    scripts/probe/install-qemu.sh 2>&1; export PATH=/opt/local/bin:$PATH
  fi
  echo "[QEMU ready at $SECONDS s]"
  [ -s arm64-boot-test/rig/build ] && { VERSION=0.0.0 arm64-boot-test/build.sh 2>&1 | tail -80; echo "[whole app at $SECONDS s]"
    [ "$(uname -m)" = arm64 ] && for c in plan report; do "arm64-boot-test/build/dmg/macOS Boot Test.app/Contents/Helpers/uvm-boot-test" $c 2>&1 | grep -v progress; echo "[$c at $SECONDS s]"; done; }
  arm64-boot-test/build.sh tool 2>&1 && echo "[built at $SECONDS s]" && SECONDS_EACH=${SECONDS_EACH:-100} arm64-boot-test/rig/check.sh 2>&1
}
while :; do
  n=$((n + 1)); began=$SECONDS; f=$out/$(printf %02d $n).txt
  try > "$f" & job=$!
  while kill -0 $job 2> /dev/null; do
    for _ in 1 2 3 4 5 6; do sleep 5; kill -0 $job 2> /dev/null || break; done
    ((SECONDS - began > 1200)) && { echo "[stopped after 20 minutes]" >> "$f"; ps -Ao pid,ppid,etime,command | grep -v " \[" | tail -40 | cut -c1-160 >> "$f"; pkill -P $job; pkill qemu; kill $job; }
    publish
  done
  echo "[try $n took $((SECONDS - began)) s]" >> "$f"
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
}
main; exit
