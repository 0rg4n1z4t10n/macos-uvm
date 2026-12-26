# What macOS asks for each small file that is made, copied and read in a shared folder.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
for v in vm-m*; do "$B/direct-boot.sh" --stop $v > /dev/null 2>&1; done; none_runs; h=share/t; mkdir -p $h
unset VMM_CORE; g() { guest $k "$@" 2>&1; }
export UVM_VMM_FS_TRACE=1; begin y; mkdir $h/a; for i in 1 2 3 4 5 6 7 8 9 10; do echo $i > $h/a/$i; done
asked() { # TITLE COMMAND
  l=$(wc -l < vm-y/vmm.err); g "$2" | grep real; echo "=== $1"
  tail -n +$((l + 1)) vm-y/vmm.err | tr -d '\r' | grep -a "fs request" | sed 's/uvm-vmm: fs request //' > asked.txt; awk '{print $1}' asked.txt | sort -n | uniq -c | awk '{printf "%s x op %s, ", $1, $2} END {print ""}'
  [ -z "$3" ] || cut -c1-90 asked.txt | tail -n "$3"
}
asked "made" "cd $T; mkdir n; time (for i in 1 2 3 4 5 6 7 8 9 10; do echo \$i > n/\$i; done)" 22
asked "copied" "cd $T; time cp -R a b" 75
asked "read" "cd $T; time cat a/* > /dev/null" 14
asked "copied to the VM's disk" "cd $T; time cp -R a /private/tmp/b" 24
"$B/direct-boot.sh" --stop vm-y > /dev/null 2>&1; none_runs
