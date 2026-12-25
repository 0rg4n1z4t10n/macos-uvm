#!/bin/bash
# run.sh PROGRAM [ANSWERS]: runs PROGRAM (main.swift, compiled) with a web server beside it, and says how its answers differ from those in ANSWERS.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) work=$(mktemp -d)
python3 "$here/server.py" "$work/port" &
server=$!
trap 'kill $server; rm -rf "$work"' EXIT
for _ in $(seq 600); do [ -s "$work/port" ] && break; sleep 0.1; done
"$1" "$work/files" "http://127.0.0.1:$(cat "$work/port")" > "$work/answers" 2> "$work/errors"
code=$?
if [ $# = 1 ]; then cat "$work/answers"; else diff "$2" "$work/answers" && echo "all $(wc -l < "$2") answers alike"; fi
[ $code = 0 ] || echo "ended with $code"
head -30 "$work/errors"
exit $code
