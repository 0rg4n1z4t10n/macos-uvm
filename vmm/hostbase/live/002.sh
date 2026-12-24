# Does the host's own kernel start a VM? With recovery's files first: recovery's kernel, then the host's.
# Then the host's kernel with the host's files read as the VM runs (serial console on, to see where it stops).
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"
"$B/get-basesystem.sh"
PID1=uvm EARLY='' JOB="agent net dns" UNCOMPRESS="System/Library/dyld usr/lib/dyld" INSPECT=0 "$W/vmm/recovery/mkrecovery.sh" BaseSystem.cdr rec.cdr rec-facts.txt | grep -v disk
shasum -a 256 "$HOSTKC"
recovery() { NETKEY=$KEY "$B/direct-boot.sh" rec.cdr "$VMDIR"; }
hostkernel() { cp vm-rec/boot-uuid "$VMDIR/"; cp "$HOSTKC" "$VMDIR/boot.kc"; chmod u+w "$VMDIR/boot.kc"; "$B/direct-boot.sh" rec.cdr "$VMDIR"; }
live() { "$H/hostbase.sh" live "$VMDIR"; }
boot rec recovery; shasum -a 256 vm-rec/boot.kc; guest rec 'uname -v; sw_vers; mount'; down rec
boot hostkc hostkernel; guest hostkc 'uname -v; mount; ls /dev | head -40 | tr "\n" " "'; down hostkc
BOOT_ARGS="serial=3 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1" boot live-serial live
guest live-serial 'uname -v; sw_vers; mount; df -m /; cat /var/run/uvm-init.txt; ls / /System/Library | head -80 | tr "\n" " "'; down live-serial
