#!/bin/bash
# In the VM: stacks.sh PROGRAM...: the threads of iOS's or macOS's PROGRAMs that wait for something else than work.
for n in "$@"; do
  p=$(ps axo pid,command | grep -E "/$n( |\$)" | grep -v "grep\|stacks.sh" | head -1 | awk '{print $1}'); [ -n "$p" ] || { echo "== no $n"; continue; }
  sample "$p" 1 -file "/tmp/stack.$n" > /dev/null 2>&1; echo "== $n $p"
  sed -n '/^Call graph/,/^Total number/p' "/tmp/stack.$n" | sed -E 's/ load address.*//; s/\+ [0-9,.]+ +\[0x[0-9a-f,.x]+\]//; s/^( +)[+!:| ]*/\1/' |
    awk '/Thread_/ {if (keep) printf "%s", text; text = ""; keep = 1} {text = text $0 "\n"} /start_wqthread/ {w = 1} /__workq_kernreturn/ {keep = 0}
      END {if (keep) printf "%s", text}' | cut -c1-150
done
