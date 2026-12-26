#!/bin/bash
# watch.sh SECONDS COMMAND...: runs COMMAND; if it takes longer, says where each of its processes stands and ends it.
limit=$1; shift
"$@" & top=$!
( sleep "$limit"
  kill -0 $top 2> /dev/null || exit
  tree() { echo "$1"; for c in $(ps -axo pid,ppid | awk -v p="$1" '$2 == p {print $1}'); do tree "$c"; done; }
  all=$(tree $top); echo "== not done after $limit s"; ps -o pid,ppid,stat,time,command -p "$(echo $all | tr ' ' ,)" | cut -c1-200
  for p in $all; do
    case $(ps -o comm= -p "$p") in */bash|bash|*/perl|perl|*/sh|'') continue ;; esac
    echo "-- $p $(ps -o comm= -p "$p")"
    perl -e 'alarm 20; exec @ARGV' sample "$p" 1 -mayDie -file "/tmp/s.$p" > /dev/null 2>&1; awk '/^Call graph/ {on = 1} /^Total number/ {on = 0} on' "/tmp/s.$p" 2> /dev/null | grep -v "^$" | cut -c1-170 | head -"${WATCH_LINES:-45}"
  done
  kill -9 $all 2> /dev/null ) & w=$!
wait $top; code=$?
kill $w 2> /dev/null
exit $code
