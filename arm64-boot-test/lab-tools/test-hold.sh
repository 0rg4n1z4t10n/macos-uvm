#!/bin/bash
# test-hold.sh HOLD   what hold must stop, on Linux and on macOS
h=$1 t=$(mktemp -d) bad=0; export HOLD_SAY=1
want() { local say=$1 code=$2 most=$3; shift 3; local a; a=$(perl -MTime::HiRes=time -e 'print time'); "$@" > "$t/o" 2> "$t/e"; local c=$?; local s; s=$(perl -MTime::HiRes=time -e "printf '%.1f', time - $a")
  if [ $c = "$code" ] && perl -e "exit($s > $most)"; then echo "ok    $say: $s s, $(tail -1 "$t/e")"; else echo "WRONG $say: exit $c, not $code, $s s: $(head -3 "$t/e")"; bad=1; fi; }
lives() { kill -0 "$1" 2> /dev/null && ! grep -q '^State:.*Z' "/proc/$1/status" 2> /dev/null; }
gone() { sleep 0.3; if [ ! -s "$t/$1" ]; then echo "WRONG $1 never ran"; bad=1; elif lives "$(cat "$t/$1")"; then echo "WRONG $1 still runs"; kill -9 "$(cat "$t/$1")"; bad=1; else echo "ok    $1 is gone"; fi; }
eat='my @a; push @a, [1, 2, 3, 4] for 1 .. 14000000'
want "memory without end" 137 20 "$h" 600 60 perl -e "$eat"
want "memory in large pieces" 137 20 "$h" 600 60 perl -e 'my @a; push @a, "x" x 50000000 for 1 .. 60'
want "ten children, each a tenth over" 137 30 "$h" 600 60 bash -c 'for i in 1 2 3 4 5 6 7 8 9 10; do perl -e "my \$a = q(x) x 80000000; sleep 30" & done; wait'
want "a child on its own eats, its parent has ended" 137 30 "$h" 600 60 bash -c "perl -MPOSIX -e 'if (!fork) { setsid(); if (!fork) { open F, q(>), q($t/orphan); print F \$\$; close F; $eat } sleep 1; exit } sleep 2; exit 0'; sleep 40"
gone orphan
want "time" 124 5 "$h" 600 2 bash -c "sleep 50 & echo \$! > $t/sleeper; wait"
gone sleeper
want "a program that ends well" 0 5 "$h" 600 20 bash -c "sleep 60 & echo \$! > $t/left; exit 0"
gone left
want "its own exit code" 7 5 "$h" 600 20 bash -c 'exit 7'
want "no such program" 127 5 "$h" 600 20 /no/such
mkdir "$t/d"; HOLD_DIR=$t/d HOLD_ALL=1000 "$h" 700 20 sleep 3 2> /dev/null & sleep 0.5
HOLD_DIR=$t/d HOLD_ALL=1000 want "more promised than allowed" 125 2 "$h" 400 5 true
HOLD_DIR=$t/d HOLD_ALL=1000 want "as much as allowed" 0 3 "$h" 200 5 true
wait; HOLD_DIR=$t/d HOLD_ALL=1000 want "free again afterwards" 0 3 "$h" 900 5 true
HOLD_FREE=101 want "the machine's memory is short" 125 2 "$h" 200 5 true
"$h" 600 30 bash -c "sleep 60 & echo \$! > $t/stopped; wait" 2> /dev/null & p=$!; sleep 0.7; kill -TERM $p; wait $p; gone stopped
exit $bad
