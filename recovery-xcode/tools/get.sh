#!/bin/bash
# get.sh GUEST_FILE LOCAL_FILE: copy a small file out of the VM over its serial shell.
"$VMM/ci/vmsh.py" -t 60 "perl -0777 -ne 'print unpack(\"H*\", \$_)' '$1' | fold -w 200" | python3 -c '
import sys; open(sys.argv[1], "wb").write(bytes.fromhex("".join(l.strip() for l in sys.stdin if len(l) > 1 and not l.startswith("vmsh"))))' "$2"
ls -la "$2"
