# Does this Mac's own kernel start a VM, and then its own files, read as the VM runs? Seven starts at most, on macos-15-intel:
# recovery's files (HFS+) with recovery's kernel, the same with the host's, live mode with messages, then live and recovery in turns.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; . "$H/ci/hfs.sh"; build && REPACK='' both_disks || exit 1
ls -lO /System/Library/KernelCollections /System/Library/Kernels /System/Library/Templates/Data 2>&1; shasum -a 256 "$HOSTKC" kit/boot.kc
for k in "$HOSTKC" kit/boot.kc; do echo "-- $k"; python3 "$H/ci/kcinfo.py" "$k" virtio filesystems IOStorageFamily Networking AppleACPI IOPCI BSDClient; done
mkdir hostkit; cp "$HOSTKC" hostkit/boot.kc; chmod u+w hostkit/boot.kc
export NET=1; for d in kit hostkit; do python3 "$W/vmm/guest/netkey.py" $d/boot.kc "$KEY"; done
log="serial=3 delay_above_gb=1 max_valid_dma_addr=512 keepsyms=1"
says() { grep -a "Darwin Kernel Version\|mountroot\|panic\|BSD root\|UVM-PID1" "vm-$1/serial.log" | head -8 | cut -c1-200; }
one hfs-rec; down hfs-rec
KIT=hostkit BOOT_ARGS=$log one hfs-hostkc; says hfs-hostkc; guest hfs-hostkc 'uname -v; mount'; down hfs-hostkc
VMM_CORE=/usr/bin/true "$H/hostbase.sh" live vm-map; ls -l "$HOME"/Library/Caches/macos-uvm/host/*
live() { NETKEY=$KEY "$H/hostbase.sh" live "$VMDIR"; }
BOOT_ARGS=$log LIMIT=60 boot live-log live; steps live-log; says live-log
[ -s vm-live-log/ready.json ] || { down live-log; exit 1; }
guest live-log 'uname -v; sw_vers; mount; df -m /; ls / /System/Library | head -80 | tr "\n" " "; ls -l /System/Library/dyld; /usr/bin/true && echo true runs; /bin/zsh -c "echo zsh runs"'; down live-log
for r in 1 2; do boot live-$r live; steps live-$r; down live-$r; one hfs-$r; down hfs-$r; done
python3 "$H/ci/pairs.py" log hfs live
