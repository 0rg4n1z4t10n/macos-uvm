#!/bin/bash
# session.sh LANE: tests builds on this Mac, one after another, as compat/ci/session.json on this branch says (a list for each
# lane). It reads the branch again before each one, so fixes and new items reach a Mac that is already running; it ends when
# there has been nothing new for IDLE seconds (300). An item is a build number, with settings for versions.py after it if needed:
#   "24H350"   "24H350 BOOTS=1 FRESH=1"   (FRESH: make the base disk again)   "24H350 TRY=2"   (once more)
# Each result goes to compat/results on this branch: BUILD.json, and BUILD.txt with the ends of the logs. Text only.
set -uo pipefail
lane=$1; top=$PWD; done_items=$'\n'; prepared=; idle=0; end=$((SECONDS + 280 * 60))
git config user.name "github-actions[bot]"; git config user.email "41898282+github-actions[bot]@users.noreply.github.com"

newest() { git fetch -q --depth 1 origin "$GITHUB_REF_NAME" && git checkout -q -f -B session FETCH_HEAD; }

# Says what this Mac does now: GitHub loses one now and then, and tells only after 45 minutes.
begins() { # ITEM
  for _ in 1 2 3; do
    newest && mkdir -p compat/results && echo "$(date -u +%FT%TZ) run $GITHUB_RUN_ID: $1" > "compat/results/lane-$lane.txt" && git add compat/results &&
      git commit -qm "lane $lane: $1" && git push -q origin "session:$GITHUB_REF_NAME" && return
    sleep $((RANDOM % 5 + 1))
  done
}

save() { # BUILD
  local work f; work=$(mktemp -d)
  { echo "run $GITHUB_RUN_ID, $(sw_vers -productVersion), $(sysctl -n machdep.cpu.brand_string)"; echo "== log"; tail -c 12000 "out/results/$1.log"
    for f in "out/results/$1".*serial.log "out/results/$1".*vmm.err; do
      [ -s "$f" ] || continue
      printf '\n== %s\n' "${f##*/}"; LC_ALL=C tr -cd '\11\12\40-\176' < "$f" | cut -c1-400 > "$work/part"
      if [ "$(wc -c < "$work/part")" -le 20000 ]; then cat "$work/part"; else head -c 6000 "$work/part"; printf '\n...\n'; tail -c 14000 "$work/part"; fi
    done; } > "$work/$1.txt" 2>&1
  cp "out/results/$1.json" "$work/"
  for _ in 1 2 3 4 5 6 7 8; do
    newest && mkdir -p compat/results && cp "$work/$1.json" "$work/$1.txt" compat/results/ && git add compat/results &&
      { git diff --cached --quiet || git commit -qm "results: $1, run $GITHUB_RUN_ID"; } && git push -q origin "session:$GITHUB_REF_NAME" && return
    sleep $((RANDOM % 8 + 2))
  done
  echo "the result of $1 couldn't be pushed" >&2
}

while [ $SECONDS -lt $end ]; do
  newest || { sleep 20; continue; }
  item=
  while read -r i; do case $done_items in *$'\n'"$i"$'\n'*) ;; *) item=$i; break ;; esac; done < <(jq -r --argjson n "$lane" '.[$n] // [] | .[]' compat/ci/session.json)
  if [ -z "$item" ]; then
    [ $idle -lt "${IDLE:-300}" ] || break
    idle=$((idle + 20)); sleep 20; continue
  fi
  idle=0; read -ra parts <<< "$item"; build=${parts[0]}
  key=$(cat compat/vmm-ref compat/vmm-patches/* | shasum | cut -c1-12)
  if [ "$key" != "$prepared" ]; then rm -rf "$top/vmm-src"; rm -rf out/work; compat/ci/mac-prepare.sh && prepared=$key || { sleep 30; continue; }; fi
  done_items+=$item$'\n'
  echo "::group::$item"; begins "$item"
  case " $item " in *" FRESH=1 "*) rm -rf "out/work/$build" ;; esac
  rm -f "out/results/$build".*
  env KEEP=1 SEARCH=0 ${parts[@]+"${parts[@]:1}"} compat/test/versions.py --vmm vmm-src --out out "$build"
  [ -f "out/results/$build.json" ] && save "$build"
  echo "::endgroup::"; df -h / | tail -1
done
