# Does this Mac's own kernel start a VM, and then its own files, read as the VM runs, and how do both modes compare? Nine starts at most,
# on macos-15-intel, all with direct-boot.sh's defaults: recovery's base, the same files with the host's kernel, live mode, an image of the host's files.
. "$GITHUB_WORKSPACE/vmm/hostbase/ci/lib.sh"; build && "$B/mkbase.sh" rec || exit 1
export NET=1 NETKEY=$KEY
ls -lO /System/Library/KernelCollections; shasum -a 256 "$HOSTKC" rec/boot.kc
for k in "$HOSTKC" rec/boot.kc; do echo "-- $k"; python3 "$H/ci/kcinfo.py" "$k" virtio filesystems IOStorageFamily Networking AppleACPI IOPCI BSDClient; done
log="MORE_BOOT_ARGS=serial=3" off="UVM_VMM_KEXTS= UVM_VMM_LINKEDIT= UVM_VMM_LOWMEM= UVM_VMM_SET= UVM_VMM_PAGES_LATER="
says() { grep -a "Darwin Kernel Version\|mountroot\|panic\|BSD root\|UVM-PID1" "vm-$1/serial.log" | head -8 | cut -c1-200; }
up() { [ -s "vm-$1/ready.json" ]; }
base() { boot "$1" "$B/direct-boot.sh" "$2/disk.img" "vm-$1"; }
live() { "$H/hostbase.sh" live "$VMDIR"; }
image() { "$H/hostbase.sh" boot image "$VMDIR"; }

base rec-1 rec; down rec-1
mkdir hostkc; ln rec/disk.img hostkc/; cp rec/boot-uuid hostkc/; cp "$HOSTKC" hostkc/boot.kc; chmod u+w hostkc/boot.kc
export LIMIT=60
base hostkc hostkc
if ! up hostkc; then down hostkc; for i in $log $off; do export "$i"; done; base hostkc-log hostkc; says hostkc-log; up hostkc-log || { export KERNEL=$PWD/rec/boot.kc; echo "live mode goes on with recovery's kernel"; }; down hostkc-log
else guest hostkc 'uname -v; sysctl kern.uuid kern.osversion; mount'; down hostkc; fi
unset UVM_VMM_KEXTS UVM_VMM_LINKEDIT UVM_VMM_LOWMEM UVM_VMM_SET UVM_VMM_PAGES_LATER MORE_BOOT_ARGS

look='uname -v; sw_vers; mount; df -m /; ls / /System/Library | head -80 | tr "\n" " "; ls -l /System/Library/dyld; /usr/bin/true && echo true runs; /bin/zsh -c "echo zsh runs"; /usr/bin/python3 --version; /usr/bin/git --version; /usr/bin/ssh -V; ls /usr/bin | wc -l'
( time VMM_CORE=/usr/bin/true "$H/hostbase.sh" live vm-map ) 2>&1; ls -l "$HOME"/Library/Caches/macos-uvm/host/*
boot live-1 live
if ! up live-1; then down live-1; MORE_BOOT_ARGS=serial=3 boot live-log live; says live-log; tail -c 6000 vm-live-log/serial.log; up live-log && guest live-log "$look"; down live-log; exit; fi
guest live-1 "$look"; down live-1
boot live-2 live; down live-2; base rec-2 rec; down rec-2

df -g . | tail -1; ( time perl -e 'alarm shift; exec @ARGV' 400 "$H/hostbase.sh" image image small ) 2>&1; ls -ls image; du -sm image
[ -f image/image.json ] || exit
boot image-1 image; up image-1 && guest image-1 "$look"; down image-1
boot live-3 live; down live-3; boot image-2 image; down image-2
