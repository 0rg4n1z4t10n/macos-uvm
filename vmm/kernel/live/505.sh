# Without the kexts that recovery never loads (UVM_VMM_KEXTS): their entries, their fixups and their part of the list. Alone, then with everything
# else (most; all: without this and the fewer disk buffers): how close does that come to 2.5 s?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; build && hfs_disk || exit 1
TURN=k; try kexts k0; grep "kcboot:" "$main/log/vmm-kexts-k0.txt"; [ -s vm-hfs-kexts-k0/ready.json ] || exit 1
turns 3 full kexts; TURN=x turns 3 full most all; traced kt-n kt; cat log/rows.txt
