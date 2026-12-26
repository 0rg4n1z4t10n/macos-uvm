#!/bin/bash
# Run the numbered scripts recovery-xcode/live/NNN.sh of this branch as they
# are pushed, starting at the number in ci/start, and push their output to
# branch vmm-logs/<run>-xcode. One runner then serves many experiments
# instead of one queue wait each. Stops after IDLE_MIN minutes without a new
# script, or on a script that contains only "stop". A script whose first line
# is "#now" starts while others still run; any other waits for all of them.
# On a re-run (session-watch.yml starts one when the Mac is lost) it takes the logs
# so far, runs the scripts in ci/start's setup="NNN NNN" again and goes on with the
# script that was cut off, and so after STARTS_MAX VMs on one Mac (vmm/ci/starts.sh).
set -uo pipefail
IDLE_MIN=${IDLE_MIN:-8}
root=$GITHUB_WORKSPACE; branch=$GITHUB_REF_NAME
token=$GITHUB_TOKEN; unset GITHUB_TOKEN
export OUT=$root/out; mkdir -p "$OUT/log"
logurl="https://x-access-token:$token@github.com/$GITHUB_REPOSITORY"
. "$root/recovery-xcode/ci/start"
attempt=${GITHUB_RUN_ATTEMPT:-1} todo=()
. "$root/vmm/ci/starts.sh"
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

# Syntax errors in script FILE and the Python in it; fails if there are any.
sound() {
  bash -n "$root/$1" 2>&1 || return
  local found rc
  found=$(python3 "$root/vmm/ci/check/scripts.py" --live "$root" "$1" 2> /dev/null); rc=$?
  [ -n "$found" ] && echo "$found"
  [ -z "$found" ] || [ "$rc" != 1 ]
}

if [ "$attempt" -gt 1 ] && tgit clone -q --depth 1 -b "vmm-logs/$GITHUB_RUN_ID-xcode" "https://github.com/$GITHUB_REPOSITORY" "$OUT/before" 2> /dev/null; then
  rm -rf "$OUT/before/.git"; cp -R "$OUT/before/." "$OUT/log/"; rm -rf "$OUT/before"
  mv "$OUT/log/ready.txt" "$OUT/log/ready-$((attempt - 1)).txt"
  tgit -C "$root" fetch -q --depth 1 origin "$branch" && git -C "$root" checkout -qf FETCH_HEAD
  while [ -f "$OUT/log/$(printf %03d $n).log" ]; do
    cut=$OUT/log/$(printf %03d $n).log
    if ! grep -q '^\[exit ' "$cut" && [ "$(head -1 "$root/recovery-xcode/live/$(printf %03d $n).sh")" != "#now" ]; then
      break
    fi
    n=$((n + 1))
  done
  for cut in "$OUT"/log/[0-9][0-9][0-9].log; do
    s=${cut##*/}; s=${s%.log}
    [ -f "$cut" ] && [ $((10#$s)) -ge $n ] && mv "$cut" "${cut%.log}-lost$((attempt - 1)).log"
  done
  for s in ${setup:-}; do [ $((10#$s)) -lt $n ] && todo+=("$s"); done
fi
echo "ready at $(date -u)" > "$OUT/log/ready.txt"; starts_begin; push
while :; do
  for p in $pids; do
    kill -0 "${p%%:*}" 2>/dev/null && { idle=$SECONDS; continue; }
    IFS=: read -r id num began <<< "$p"; l=$OUT/log/$num.log
    wait "$id"; echo "[exit $? after $((SECONDS - began)) s]" >> "$l"; cat "$l"; pids=${pids/ $p / }; idle=$SECONDS
  done
  if [ "$pids" != " " ] && starts_over; then
    for p in $pids; do IFS=: read -r id num began <<< "$p"; starts_cut "$id" "$OUT/log/$num.log" || cat "$OUT/log/$num.log"; done
    pids=" "; [ "$starts_ran" = 0 ] || starts_next_mac
    break
  fi
  tgit -C "$root" fetch -q --depth 1 origin "$branch" && git -C "$root" checkout -qf FETCH_HEAD
  if [ "$pids" = " " ] && [ ${#todo[@]} -gt 0 ]; then
    k=${todo[0]}; log=$OUT/log/$k-again$((attempt - 1)).log
    echo "== $k again, on a new Mac" > "$log"; cp "$root/recovery-xcode/live/$k.sh" "$OUT/cmd-$k-again.sh"
    ( cd "$OUT" && exec bash "$OUT/cmd-$k-again.sh" ) >> "$log" 2>&1 < /dev/null &
    pids="$pids$!:${todo[0]}-again$((attempt - 1)):$SECONDS "; todo=(${todo[@]:1}); push; continue
  fi
  f=$root/recovery-xcode/live/$(printf %03d $n).sh
  if [ -f "$f" ] && { [ "$pids" = " " ] || [ "$(head -1 "$f")" = "#now" ]; }; then
    [ "$(cat "$f")" = stop ] && { echo "stopped by script $n"; break; }
    starts_wait "$f" && { starts_next_mac; break; }
    new=$OUT/log/$(printf %03d $n).log
    echo "== $n" > "$new"
    if ! sound "${f#"$root/"}" >> "$new" || { starts_refuse "$f" >> "$new"; [ -n "$(starts_refuse "$f")" ]; }; then
      printf 'not run: fix it and push it as script %d\n[exit 2 after 0 s]\n' $((n + 1)) >> "$new"
      cat "$new"; n=$((n + 1)) idle=$SECONDS; push; continue
    fi
    log=$new
    cp "$f" "$OUT/cmd-$n.sh"
    ( cd "$OUT" && exec bash "$OUT/cmd-$n.sh" ) >> "$log" 2>&1 < /dev/null &
    pids="$pids$!:$(printf %03d $n):$SECONDS "; n=$((n + 1)) starts_ran=$((starts_ran + 1))
  fi
  date -u "+%H:%M" > "$OUT/log/heartbeat.txt"
  push
  [ "$pids" = " " ] && ((SECONDS - idle > IDLE_MIN * 60)) && { echo "no new script for $IDLE_MIN minutes"; break; }
  sleep 4
done
push
