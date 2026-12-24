#!/bin/bash
# Run the numbered scripts recovery-xcode/live/NNN.sh of this branch as they
# are pushed, starting at the number in ci/start, and push their output to
# branch vmm-logs/<run>-xcode. One runner then serves many experiments
# instead of one queue wait each. Stops after IDLE_MIN minutes without a new
# script, or on a script that contains only "stop". A script whose first line
# is "#now" starts while others still run; any other waits for all of them.
set -uo pipefail
IDLE_MIN=${IDLE_MIN:-25}
root=$GITHUB_WORKSPACE; branch=$GITHUB_REF_NAME
token=$GITHUB_TOKEN; unset GITHUB_TOKEN
export OUT=$root/out; mkdir -p "$OUT/log"
logurl="https://x-access-token:$token@github.com/$GITHUB_REPOSITORY"
. "$root/recovery-xcode/ci/start"
n=$((10#$first)) pids=" " idle=$SECONDS sum=""

# starting a VM's network can cut a git connection, which would then hang
tgit() { perl -e 'alarm 30; exec @ARGV' git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=10 "$@"; }

push() {
  local s; s=$(cd "$OUT/log" && find . -type f -exec stat -f '%N %z %m' {} + | md5)
  [ "$s" = "$sum" ] && return
  sum=$s
  local t; t=$(mktemp -d); cp -R "$OUT/log/." "$t/"
  ( cd "$t" && git init -q && git add -A &&
    git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -qm "logs at $(date -u +%T)" &&
    tgit push -qf "$logurl" "HEAD:refs/heads/vmm-logs/$GITHUB_RUN_ID-xcode" ) > /dev/null 2>&1 || sum=""
  rm -rf "$t"
}

echo "ready at $(date -u)" > "$OUT/log/ready.txt"; push
while :; do
  for p in $pids; do
    kill -0 "${p%%:*}" 2>/dev/null && { idle=$SECONDS; continue; }
    IFS=: read -r id num began <<< "$p"; l=$OUT/log/$(printf %03d "$num").log
    wait "$id"; echo "[exit $? after $((SECONDS - began)) s]" >> "$l"; cat "$l"; pids=${pids/ $p / }; idle=$SECONDS
  done
  tgit -C "$root" fetch -q --depth 1 origin "$branch" && git -C "$root" checkout -qf FETCH_HEAD
  f=$root/recovery-xcode/live/$(printf %03d $n).sh
  if [ -f "$f" ] && { [ "$pids" = " " ] || [ "$(head -1 "$f")" = "#now" ]; }; then
    [ "$(cat "$f")" = stop ] && { echo "stopped by script $n"; break; }
    log=$OUT/log/$(printf %03d $n).log
    echo "== $n" > "$log"
    cp "$f" "$OUT/cmd-$n.sh"
    ( cd "$OUT" && exec bash "$OUT/cmd-$n.sh" ) >> "$log" 2>&1 < /dev/null &
    pids="$pids$!:$n:$SECONDS "; n=$((n + 1))
  fi
  push
  [ "$pids" = " " ] && ((SECONDS - idle > IDLE_MIN * 60)) && { echo "no new script for $IDLE_MIN minutes"; break; }
  sleep 4
done
push
