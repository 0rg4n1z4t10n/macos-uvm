#!/bin/bash
# Bring the results' branches to refs/bench of the repository in this folder: fetch.sh [REMOTE]. Having none yet is no failure.
set -euo pipefail
found=$(git ls-remote "${1:-origin}" 'refs/heads/vmm-logs/*-bench')
[ -z "$found" ] || git fetch -q --depth 1 "${1:-origin}" '+refs/heads/vmm-logs/*-bench:refs/bench/*'
