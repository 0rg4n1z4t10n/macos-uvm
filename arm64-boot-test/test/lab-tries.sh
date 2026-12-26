#!/bin/bash
# lab-tries.sh: test/lab.sh once for each commit that comes to this branch while the Mac is here, so that one Mac serves several. The last try decides.
set -uo pipefail
main() {
cd "$GITHUB_WORKSPACE" || exit 1
token=$GITHUB_TOKEN; unset GITHUB_TOKEN; out=$(mktemp -d) n=0
publish() {
  local d; d=$(mktemp -d); cp -R "$out/." "$d"
  (cd "$d" && git init -q && git add -A && git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -qm "try $n" &&
   git push -qf "https://x-access-token:$token@github.com/$GITHUB_REPOSITORY" "HEAD:refs/heads/vmm-logs/$GITHUB_RUN_ID-lab") > /dev/null 2>&1
  rm -rf "$d"
}
while :; do
  n=$((n + 1)); at=$out/$n; mkdir -p "$at"; began=$SECONDS
  (git log -1 --format='%h %s'; cd arm64-boot-test/guest/remote && CGO_ENABLED=0 go build -o /tmp/uvm-remote . && cd ../../.. && arm64-boot-test/test/lab.sh "$at" /tmp/uvm-remote) > "$at/all.txt" 2>&1 & job=$!
  while kill -0 $job 2> /dev/null && ((SECONDS - began < 600)); do sleep 2; done
  kill $job 2> /dev/null && echo "[stopped after 10 minutes]" >> "$at/all.txt"; wait $job; code=$?
  echo "[try $n ended with $code after $((SECONDS - began)) s]" | tee -a "$at/all.txt"; cat "$at/all.txt"; publish
  waited=$SECONDS old=$(git rev-parse HEAD)
  while git fetch -q --depth 1 origin "$GITHUB_REF_NAME"; [ "$(git rev-parse FETCH_HEAD)" = "$old" ]; do
    ((SECONDS > 2400 || SECONDS - waited > 240)) && exit $code
    sleep 4
  done
  git checkout -qf FETCH_HEAD
  grep -q stop arm64-boot-test/test/lab-check && exit $code
done
}
main; exit
