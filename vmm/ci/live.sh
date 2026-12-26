#!/bin/bash
# Run the numbered scripts vmm/live/NNN.sh of this branch as they are pushed,
# starting at the number in vmm/ci/live-start, and push their output to
# branch vmm-logs/<run>-live (from the recovery-xcode thread's live.sh). One
# runner then serves many experiments instead of one queue wait each. Stops after IDLE_MIN minutes without a new
# script, or on a script that contains only "stop". A script whose first line
# is "#now" starts while the previous one is still running.
# On a re-run (mac_desk.py starts one when the Mac is lost) it takes the logs
# so far, runs the scripts in the start file's setup="NNN NNN" again and goes on
# with the script that was cut off. The same after STARTS_MAX VMs on one Mac (starts.sh).
set -uo pipefail
IDLE_MIN=${IDLE_MIN:-20}
root=$GITHUB_WORKSPACE; branch=$GITHUB_REF_NAME
token=$GITHUB_TOKEN; unset GITHUB_TOKEN
export OUT=$root/out; mkdir -p "$OUT/log"
logurl="https://x-access-token:$token@github.com/$GITHUB_REPOSITORY"
LIVE_DIR=${LIVE_DIR:-vmm/live} LIVE_NAME=${LIVE_NAME:-live}
. "$root/vmm/ci/$LIVE_NAME-start"
n=$((10#$first)) pid="" idle=$SECONDS sum="" beat=0
attempt=${GITHUB_RUN_ATTEMPT:-1} todo=()
. "$root/vmm/ci/starts.sh"

# A git connection can be cut and then hangs for good, and with it the whole session.
tgit() { perl -e 'alarm 30; exec @ARGV' git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=10 "$@"; }

push() {
  local s; s=$(cd "$OUT/log" && find . -type f -exec stat -f '%N %z %m' {} + | md5)
  [ "$s" = "$sum" ] && return
  sum=$s
  local t; t=$(mktemp -d); cp -R "$OUT/log/." "$t/"
  ( cd "$t" && git init -q && git add -A &&
    git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -qm "logs at $(date -u +%T)" &&
    tgit push -qf "$logurl" "HEAD:refs/heads/vmm-logs/$GITHUB_RUN_ID-$LIVE_NAME" ) > /dev/null 2>&1 || sum=""
  rm -rf "$t"
}

# What GitHub's own programs and macOS's disk services take on this Mac.
others() { perl -e 'alarm 10; exec @ARGV' sudo -n python3 "$root/vmm/hosts/others.py" "$OUT/others.json" 2>&1 | tail -1; }

# Syntax errors in script FILE and the Python in it; fails if there are any.
sound() {
  bash -n "$root/$1" 2>&1 || return
  local found rc
  found=$(python3 "$root/vmm/ci/check/scripts.py" --live "$root" "$1" 2> /dev/null); rc=$?
  [ -n "$found" ] && echo "$found"
  [ -z "$found" ] || [ "$rc" != 1 ]
}

if [ "$attempt" -gt 1 ] && tgit clone -q --depth 1 -b "vmm-logs/$GITHUB_RUN_ID-$LIVE_NAME" "https://github.com/$GITHUB_REPOSITORY" "$OUT/before" 2>/dev/null; then
  rm -rf "$OUT/before/.git"; cp -R "$OUT/before/." "$OUT/log/"; rm -rf "$OUT/before"
  mv "$OUT/log/ready.txt" "$OUT/log/ready-$((attempt - 1)).txt"
  tgit -C "$root" fetch -q --depth 1 origin "$branch" && git -C "$root" checkout -qf FETCH_HEAD
  while [ -f "$OUT/log/$(printf %03d $n).log" ]; do
    cut=$OUT/log/$(printf %03d $n).log
    if ! grep -q '^\[exit ' "$cut" && [ "$(head -1 "$root/$LIVE_DIR/$(printf %03d $n).sh")" != "#now" ]; then
      break
    fi
    n=$((n + 1))
  done
  for cut in "$OUT"/log/[0-9][0-9][0-9].log; do
    s=${cut##*/}; s=${s%.log}
    [ -f "$cut" ] && [ $((10#$s)) -ge $n ] && mv "$cut" "${cut%.log}-lost$((attempt - 1)).log"
  done
  for s in ${setup:-}; do [ $((10#$s)) -lt $n ] && todo+=($((10#$s))); done
fi
{ echo "ready at $(date -u)"; perl -e 'alarm 30; exec @ARGV' "$root/vmm/hosts/whoami.sh"; others; } > "$OUT/log/ready.txt" 2>&1; starts_begin; push
while :; do
  if [ -n "$pid" ] && ! kill -0 "$pid" 2>/dev/null; then
    wait "$pid"; echo "[exit $? after $((SECONDS - began)) s]" >> "$log"; cat "$log"; pid=""; idle=$SECONDS
  fi
  if [ -n "$pid" ] && starts_over; then
    starts_cut "$pid" "$log" || cat "$log"
    pid=""; [ "$starts_ran" = 0 ] || starts_next_mac
    break
  fi
  tgit -C "$root" fetch -q --depth 1 origin "$branch" && git -C "$root" checkout -qf FETCH_HEAD
  if [ -z "$pid" ] && [ ${#todo[@]} -gt 0 ]; then
    k=$(printf %03d "${todo[0]}"); todo=(${todo[@]:1})
    log=$OUT/log/$k-again$((attempt - 1)).log began=$SECONDS
    echo "== $k again, on a new Mac" > "$log"; cp "$root/$LIVE_DIR/$k.sh" "$OUT/cmd-$k-again.sh"
    ( cd "$OUT" && exec bash "$OUT/cmd-$k-again.sh" ) >> "$log" 2>&1 < /dev/null &
    pid=$!; push; continue
  fi
  f=$root/$LIVE_DIR/$(printf %03d $n).sh
  if [ -f "$f" ] && { [ -z "$pid" ] || [ "$(head -1 "$f")" = "#now" ]; }; then
    [ -n "$pid" ] && { side=$OUT/log/$(printf %03d $n).log; cp "$f" "$OUT/cmd-$n.sh"
      ( cd "$OUT" && exec bash "$OUT/cmd-$n.sh" ) > "$side" 2>&1 < /dev/null & n=$((n + 1)); sleep 4; continue; }
    [ "$(cat "$f")" = stop ] && { echo "stopped by script $n"; break; }
    starts_wait "$f" && { starts_next_mac; break; }
    new=$OUT/log/$(printf %03d $n).log
    echo "== $n" > "$new"
    if ! sound "${f#"$root/"}" >> "$new" || { starts_refuse "$f" >> "$new"; [ -n "$(starts_refuse "$f")" ]; }; then
      printf 'not run: fix it and push it as script %d\n[exit 2 after 0 s]\n' $((n + 1)) >> "$new"
      cat "$new"; n=$((n + 1)) idle=$SECONDS; push; continue
    fi
    log=$new began=$SECONDS
    cp "$f" "$OUT/cmd-$n.sh"
    ( cd "$OUT" && exec bash "$OUT/cmd-$n.sh" ) >> "$log" 2>&1 < /dev/null &
    pid=$!; n=$((n + 1)) starts_ran=$((starts_ran + 1))
  fi
  ((SECONDS - beat >= 60)) && { beat=$SECONDS
    others >> "$OUT/log/others.txt"
    { date -u +%T; memory_pressure -Q 2>&1 | tail -1; vm_stat | grep -E "free|wired|compressor"; df -h / | tail -1
      ps -axo pid,rss,%cpu,etime,command -r | head -6 | cut -c1-150; } > "$OUT/log/heartbeat.txt" 2>&1; }
  echo "$(date -u +%T) $(vm_stat | awk '/Pages (free|wired|purgeable)|File-backed|stored in compressor/ {gsub("\\.", ""); printf "%s %d MB, ", ($0 ~ /free/ ? "free" : $0 ~ /wired/ ? "wired" : $0 ~ /File/ ? "files" : $0 ~ /purge/ ? "purgeable" : "compressed"), $NF * 4096 / 1048576}')" >> "$OUT/log/memory.txt"
  tail -n 300 "$OUT/log/memory.txt" > "$OUT/memory.tmp" && mv "$OUT/memory.tmp" "$OUT/log/memory.txt"
  push
  [ -z "$pid" ] && ((SECONDS - idle > IDLE_MIN * 60)) && { echo "no new script for $IDLE_MIN minutes"; break; }
  sleep 4
done
"$root/vmm/ci/vm-down.sh" >> "$OUT/log/vm-down.log" 2>&1
push
