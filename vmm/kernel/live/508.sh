# Without the kexts that recovery never loads (UVM_VMM_KEXTS): their entries, their fixups and their part of the list. Alone, then with everything
# else that uses fewer pages, and with the pages used ahead: how close does that come to 2.5 s?
. "$GITHUB_WORKSPACE/vmm/kernel/trace.sh"; hfs_disk && build || exit 1
TURN=k; try kexts k0; grep "kcboot:" "$main/log/vmm-kexts-k0.txt"; [ -s vm-hfs-kexts-k0/ready.json ] || exit 1
turns 3 full kexts; TURN=x; lists all+buf+kexts; turns 3 full all+buf+kexts ahead+all+buf+kexts; grep -h "ahead: " "$main"/log/vmm-ahead*-x*.txt; cat log/rows.txt
