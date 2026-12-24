#!/bin/bash
# beacon.sh FILE...: every 20 s, force-push the given files (globs are
# re-expanded each time) as one commit to branch vmm-logs/<run>-<job>.
# A job whose runner hangs loses its log; this keeps what it had so far.
# Needs GITHUB_TOKEN and contents: write. Pushes made with GITHUB_TOKEN
# start no workflows.
br="vmm-logs/${GITHUB_RUN_ID:-local}-${GITHUB_JOB:-job}"
url="https://x-access-token:${GITHUB_TOKEN}@github.com/${GITHUB_REPOSITORY}"
patterns=("$@")
# ONCE=1: push once now and exit (a job's last step).
while true; do
  [ -z "${ONCE:-}" ] && sleep 20
  tmp=$(mktemp -d)
  for p in "${patterns[@]}"; do for f in $p; do [ -f "$f" ] && cp "$f" "$tmp/" 2>/dev/null; done; done
  ( cd "$tmp" && date -u > beacon-time.txt && git init -q && git add -A &&
    git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -qm "logs at $(date -u +%T)" &&
    perl -e 'alarm 30; exec @ARGV' git -c http.lowSpeedLimit=1 -c http.lowSpeedTime=10 push -qf "$url" HEAD:"refs/heads/$br" ) >/dev/null 2>&1
  rm -rf "$tmp"
  [ -n "${ONCE:-}" ] && exit 0
done
