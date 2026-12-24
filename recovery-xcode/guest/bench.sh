#!/bin/bash
# Small speed check, for the VM and for its host: seconds each.
now() { perl -MTime::HiRes=time -e 'printf "%.3f\n", time' 2> /dev/null || date +%s; }
t() { local n=$1 a b; shift; a=$(now); "$@" > /dev/null 2>&1; b=$(now); echo "$n $(echo "$b $a" | awk '{printf "%.2f", $1 - $2}')"; }
t "100 program starts:" bash -c 'for i in $(seq 100); do /usr/bin/true; done'
t "100 forks:" bash -c 'for i in $(seq 100); do ( : ); done'
t "20 million additions:" perl -e '$x += $_ for 1..20000000'
t "touch 400 MB of memory:" perl -e '$x = "a" x 400000000'
t "300,000 small reads and writes:" dd if=/dev/zero of=/dev/null bs=1 count=300000
