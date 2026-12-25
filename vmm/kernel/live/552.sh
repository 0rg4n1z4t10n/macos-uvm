# After 551. Not on a slow Mac: the kernel's first time from us (new+kept) against the clock's driver (ask), and with two small cuts on top (trim: no walk over
# the kexts' headers, no search for Apple's hypervisor).
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
if [ "$(cat class 2> /dev/null)" = slow ]; then
  vm_to_vm
else
  keeper 2048; KIND=prof try new+kept p; TURN=i turns 5 new+kept new+kept+ask new+kept+trim; keeper 0
  grep -h "slide of\|the kernel asks\|the kernel gets\|all threads" "$main"/log/vmm-new+kept*.txt | sort | uniq -c
fi
cat log/rows.txt
