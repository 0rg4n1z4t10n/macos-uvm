# Why a name isn't dropped: the requests behind one change.
. "$GITHUB_WORKSPACE/vmm/ports/prep.sh"
"$B/direct-boot.sh" --stop vm-b > /dev/null 2>&1; "$B/direct-boot.sh" --stop vm-d > /dev/null 2>&1; none_runs
strings - "$W"/vmm/guest/build/uvm-init-x86_64 | grep -E "nowhere|uvm-settle|refresh needs"; ls -la "$W"/vmm/guest/build/uvm-init-x86_64 base/disk.img
export UVM_VMM_FS_TRACE=1; begin e; h=share/t; echo first > $h/a; guest e "cat $T/a"
t() { local n; n=$(wc -l < vm-e/vmm.err); echo "=== $1"; eval "$2"; sleep 0.3; tail -n +$((n + 1)) vm-e/vmm.err | grep -a "virtio-fs\|fs request" | sed 's/uvm-vmm: fs request//' | head -40; }
t "changed" 'echo other > $h/a'
t "by hand" 'guest e "$P drop $T/a; cat $T/a"'
t "changed by hand" 'python3 "$B/uvmctl.py" --vsock vm-e exec -- $P drop $T/a; guest e "cat $T/a"'
t "replaced" 'echo new > $h/a.new; mv $h/a.new $h/a'
t "read" 'guest e "cat $T/a"'
grep -a "virtio-fs" vm-e/vmm.err
echo "=== copying"; mkdir share/in; for i in $(seq 100); do head -c 1300000 /dev/urandom > share/in/$i; done
n=$(wc -l < vm-e/vmm.err); (sleep 1; sample "$(pgrep -f uvm-vmm-core | head -1)" 2 2> /dev/null | grep -A40 "shared folder" | grep -E "shared folder|in uvm-vmm-core|libsystem_kernel" | sed 's/\[.*//' | sort | uniq -c | sort -rn | head -40) & guest e "cd $M; time cp -R in t/out" 2>&1; wait
tail -n +$((n + 1)) vm-e/vmm.err | grep -a "fs request" | sed 's/.*request \([0-9]*\) .*/\1/' | sort -n | uniq -c | tr '\n' ','; echo
tail -n +$((n + 1)) vm-e/vmm.err | grep -a "fs request" | sed 's/uvm-vmm: fs request//' | sed -n 300,330p
