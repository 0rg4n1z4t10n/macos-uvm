#!/bin/bash
# waits.sh RUN...: how long each Mac job of these runs waited for its runner, every attempt.
for run; do
  gh api "repos/${GITHUB_REPOSITORY:-0rg4n1z4t10n/macos-uvm}/actions/runs/$run/jobs?filter=all&per_page=100" --jq '
    .jobs[] | select((.labels[0] | startswith("macos")) and .conclusion != "skipped" and (.status != "completed" or .runner_name != "")) |
    (if .runner_name == "" or .runner_name == null then now else (.started_at | fromdate) end) as $s |
    [.labels[0], .created_at, (($s - (.created_at | fromdate)) / 60 * 10 | round / 10 | tostring) + " min",
     (if .runner_name == "" or .runner_name == null then "still waiting" else "started" end)] | @tsv'
done | sort
