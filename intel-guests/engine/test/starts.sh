#!/bin/bash
# starts.sh FOLDER: our kernels on the engine, on an emulated arm64 machine. FOLDER has uvm-vmm-core (arm64 Linux), test-kernel.kc, init, pages, wide, moved, across, flags,
# across-pages, mavericks.kernel and sequoia.kernel. Prints a line for each start; exits 1 if one of them doesn't get to its end.
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd) folder=$1 uuid=5a6b7c8d-0123-4567-89ab-cdef01234567 bad=0
mkdir -p "$folder/log"
vmm="./uvm-vmm-core -A -H -P -u -w -s 0:0,hostbridge -s 31,lpc -l com1,stdio"

start() { # NAME PROCESSORS KERNEL
  local work; work=$(mktemp -d)
  ln -s "$(realpath "$folder/uvm-vmm-core")" "$(realpath "$folder/init")" "$(realpath "$folder/$3")" "$work"
  "$here/machine.sh" -t 170 "$work" "export UVM_VMM_RAMDISK=init; $vmm -c $2 -m 1024M -f 'kcboot,$3,$uuid,serial=3 debug=0x8 rd=md0' 2>&1 | cat" > "$folder/log/$1.txt" 2>&1
  rm -rf "$work"
  if grep -q '^UVM-INIT done' "$folder/log/$1.txt" && grep -q 'ended with a reset' "$folder/log/$1.txt"; then echo "$1: good"; else echo "$1: failed"; tail -25 "$folder/log/$1.txt"; return 1; fi
}

again() { # NAME KERNEL: the second start begins with the first one's translations
  local work; work=$(mktemp -d)
  ln -s "$(realpath "$folder/uvm-vmm-core")" "$(realpath "$folder/init")" "$(realpath "$folder/$2")" "$work"
  "$here/machine.sh" -t 170 "$work" "export UVM_VMM_RAMDISK=init UVM_VMM_ENGINE_KEPT=/tmp/kept LC_HVDBT_TIGHT=0; for i in 1 2; do $vmm -c 1 -m 1024M -f 'kcboot,$2,$uuid,serial=3 debug=0x8 rd=md0' 2>&1 | cat; done" > "$folder/log/$1.txt" 2>&1
  rm -rf "$work"
  grep -a '^engine: ' "$folder/log/$1.txt" | sed "s/^/$1: /"
  if [ "$(grep -c '^UVM-INIT done' "$folder/log/$1.txt")" = 2 ] && awk '/^engine: / { n = $2; back = $5 } END { exit !(n < 1000 && back > 5000) }' "$folder/log/$1.txt"; then echo "$1: good"; else echo "$1: failed"; tail -25 "$folder/log/$1.txt"; return 1; fi
}

shared() { # NAME PROCESSORS PROGRAM: processes that share translated code and change it under their own feet (pages.c), or enter more of it than a table holds (wide.c)
  local work; work=$(mktemp -d)
  ln -s "$(realpath "$folder/uvm-vmm-core")" "$(realpath "$folder/$3")" "$(realpath "$folder/mavericks.kernel")" "$work"
  "$here/machine.sh" -t 320 "$work" "export UVM_VMM_RAMDISK=$3 UVM_VMM_ENGINE_WHERE=1 UVM_VMM_ENGINE_CENSUS=1; $vmm -c $2 -m 1024M -f 'kcboot,mavericks.kernel,$uuid,serial=3 debug=0x8 rd=md0' 2>&1 | cat" > "$folder/log/$1.txt" 2>&1
  rm -rf "$work"
  if grep -q '^UVM-INIT wrong in the first process: 0' "$folder/log/$1.txt" && grep -q '^UVM-INIT wrong in all: 0' "$folder/log/$1.txt" &&
    awk '/^engine: .* shared pages found inside the VM/ { shared = $2 + $11 + $(NF - 3) } END { exit !(shared > 1000) }' "$folder/log/$1.txt"; then echo "$1: good"; else echo "$1: failed"; tail -25 "$folder/log/$1.txt"; return 1; fi
}

checks() { # NAME PROCESSORS KNOWN_FAILURES OPTIONS
  local work failed; work=$(mktemp -d)
  ln -s "$(realpath "$folder/uvm-vmm-core")" "$(realpath "$folder/test-kernel.kc")" "$work"
  "$here/machine.sh" -t 170 "$work" "$vmm -c $2 -m 64M -s 5,virtio-rnd -f 'kcboot,test-kernel.kc,$uuid,kvm uuid=$uuid megabytes=64 $4' 2>&1 | cat" > "$folder/log/$1.txt" 2>&1
  rm -rf "$work"
  failed=$(sed -n 's/^FAIL \([^ ]*\).*/\1/p' "$folder/log/$1.txt" | grep -vxE "$3")
  if grep -q '^DONE' "$folder/log/$1.txt" && [ -z "$failed" ]; then echo "$1: good, $(grep '^DONE' "$folder/log/$1.txt")"; else echo "$1: failed: ${failed:-no end}"; tail -25 "$folder/log/$1.txt"; return 1; fi
}

moved() { # the same code at many addresses (moved.c): each copy of a translation is compared with a new one
  local work; work=$(mktemp -d)
  ln -s "$(realpath "$folder/uvm-vmm-core")" "$(realpath "$folder/moved")" "$(realpath "$folder/mavericks.kernel")" "$work"
  "$here/machine.sh" -t 170 "$work" "export UVM_VMM_RAMDISK=moved UVM_VMM_ENGINE_WHERE=1 UVM_VMM_ENGINE_CENSUS=1 LC_HVDBT_TIGHT=0; for how in check 1; do UVM_VMM_ENGINE_MODELS=\$how $vmm -c 4 -m 1024M -f 'kcboot,mavericks.kernel,$uuid,serial=3 debug=0x8 rd=md0' 2>&1 | cat; done" > "$folder/log/moved.txt" 2>&1
  rm -rf "$work"
  if [ "$(grep -c '^UVM-INIT wrong in .*: 0' "$folder/log/moved.txt")" = 4 ] && [ "$(grep -c 'models of blocks.* used [0-9]\{4,\} times.* 0 wrong' "$folder/log/moved.txt")" = 2 ]; then echo "moved: good"; else echo "moved: failed"; grep '^UVM-INIT' "$folder/log/moved.txt"; tail -25 "$folder/log/moved.txt"; return 1; fi
}

own() { # NAME PROGRAM PROCESSORS OPTIONS: a program of ours that counts what is wrong: flags (flags.py), away (away.c)
  local work; work=$(mktemp -d)
  ln -s "$(realpath "$folder/uvm-vmm-core")" "$(realpath "$folder/$2")" "$(realpath "$folder/mavericks.kernel")" "$work"
  "$here/machine.sh" -t 170 "$work" "export UVM_VMM_RAMDISK=$2 ${4:-}; $vmm -c $3 -m 1024M -f 'kcboot,mavericks.kernel,$uuid,serial=3 debug=0x8 rd=md0' 2>&1 | cat" > "$folder/log/$1.txt" 2>&1
  rm -rf "$work"
  if grep -q '^UVM-INIT wrong in all: 0' "$folder/log/$1.txt"; then echo "$1: good"; else echo "$1: failed"; tail -25 "$folder/log/$1.txt"; return 1; fi
}

pages() { # a kernel of ours that writes from one page into another that is a page table, or was one (across-pages.c)
  local work; work=$(mktemp -d)
  ln -s "$(realpath "$folder/uvm-vmm-core")" "$(realpath "$folder/across-pages")" "$work"
  "$here/machine.sh" -t 100 "$work" "$vmm -c $1 -m 256M -f multiboot,across-pages 2>&1 | cat" > "$folder/log/across-pages-$1.txt" 2>&1
  rm -rf "$work"
  if grep -q '^UVM-INIT wrong in all: 0' "$folder/log/across-pages-$1.txt"; then echo "across-pages-$1: good"; else echo "across-pages-$1: failed"; tail -25 "$folder/log/across-pages-$1.txt"; return 1; fi
}

both() { # two commands side by side
  $1 & local first=$!
  $2 || bad=1
  wait $first || bad=1
}

both "start mavericks 1 mavericks.kernel" "start sequoia 1 sequoia.kernel"
both "start several 4 sequoia.kernel" "again kept mavericks.kernel"
both "shared pages 1 pages" "shared pages-several 4 pages"
both "shared across 1 across" "shared across-several 4 across"
shared wide 4 wide || bad=1
both "own flags flags 2" "own flags-exact flags 1 UVM_VMM_ENGINE_DENSE=0"
both "own away away 4 UVM_VMM_ENGINE_OWN_MB=2" "own apart apart 4"
moved || bad=1
both "pages 1" "pages 4"
# By itself, as some checks count what comes in a second.
checks devices 1 'single-step|watchpoint|trap-nm|trap-xm|trap-gp-msr|mmio-lapic|pic-.*|handover-.*' 'skip=interrupts-with-msr-faults,handover-fresh-memory' || bad=1
exit $bad
