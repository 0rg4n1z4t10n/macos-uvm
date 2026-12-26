# Sourced by the sessions' live.sh. A Mac of GitHub's wears out by VM starts (docs/silent-macs.md), so after STARTS_MAX of them the session goes on with
# its next script on a new Mac. Every VM counts, also those of uvm build and those that fail. A script says "#starts N" in one of its first five lines
# if it starts more than one VM: then it isn't begun on a Mac that has no room for them. One that starts more than there is room for is cut off and begins
# anew on a new Mac, or ends there if it had a Mac for itself. The desk (mac_desk.py) sees the branch vmm-logs/next-RUN-ATTEMPT and starts the run again.
# Needs root, OUT, logurl, attempt and tgit.
STARTS_MAX=${STARTS_MAX:-12} starts_ran=0

starts_begin() {
  [ -f "$OUT/log/starts.txt" ] && mv "$OUT/log/starts.txt" "$OUT/log/starts-$((attempt - 1)).txt"
  : > "$OUT/log/starts.txt"
  python3 "$root/vmm/hosts/starts.py" >> "$OUT/log/starts.txt" 2> "$OUT/log/starts-errors.txt" &
  [ "$attempt" = 1 ] || tgit push -q --delete "$logurl" "vmm-logs/next-$GITHUB_RUN_ID-$((attempt - 1))" > /dev/null 2>&1 || true
}

starts() { awk 'END {print NR}' "$OUT/log/starts.txt"; }

starts_need() { local n; n=$(sed -n '1,5s/^#starts \([0-9][0-9]*\).*/\1/p' "$1" | head -1); echo "${n:-1}"; }

# Whether script FILE has to wait for a new Mac. It never does on a Mac where only the setup has run.
starts_wait() { [ "$starts_ran" -gt 0 ] && [ $(($(starts) + $(starts_need "$1"))) -gt "$STARTS_MAX" ]; }

# Why script FILE may not run at all; nothing if it may.
starts_refuse() {
  [ "$(starts_need "$1")" -le "$STARTS_MAX" ] || echo "it wants $(starts_need "$1") VM starts, and a Mac has $STARTS_MAX: split it"
  ! sed 's/#.*//' "$1" | grep -qE 'hvbench|UVM_VMM_MEM=(large|superpage)|UVM_VMM_SUPERPAGES=1' || echo "hvbench and mappings of 2 MB silence a Mac at once (docs/silent-macs.md)"
  ! sed 's/#.*//' "$1" | grep -q hvstress || grep -q '^#starts ' "$1" || echo "hvstress makes many VMs in one program: say how many with #starts N"
}

starts_over() { [ "$(starts)" -gt "$STARTS_MAX" ]; }

starts_kill() { local p; for p in $(pgrep -P "$1"); do starts_kill "$p"; done; kill -9 "$1" 2> /dev/null; }

# Ends the script with process PID and log FILE. Succeeds if it is to begin anew on the next Mac.
starts_cut() {
  starts_kill "$1"; wait "$1" 2> /dev/null
  if [ "$starts_ran" -gt 1 ]; then
    echo "cut off at VM $(starts) on this Mac: begins anew on the next" >> "$2"; mv "$2" "${2%.log}-cut$attempt.log"
  else
    printf 'cut off at VM %s: more than %s in one script, split it\n[exit 75]\n' "$(starts)" "$STARTS_MAX" >> "$2"; return 1
  fi
}

starts_next_mac() {
  echo "$(starts) VMs on this Mac: goes on with a new one"
  local t; t=$(mktemp -d)
  ( cd "$t" && git init -q && git -c user.name=uvm-ci -c user.email=uvm-ci@users.noreply.github.com commit -q --allow-empty -m "next Mac" &&
    for _ in 1 2 3 4 5; do tgit push -qf "$logurl" "HEAD:refs/heads/vmm-logs/next-$GITHUB_RUN_ID-$attempt" && break; sleep 5; done ) > /dev/null 2>&1
  rm -rf "$t"
}
