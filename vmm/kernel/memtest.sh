#!/bin/bash
# In the VM of the current folder: memtest.sh [MB]: 1 GB, or MB, filled and read back, and the kernel's own count of its memory.
uc() { sudo python3 "$GITHUB_WORKSPACE/vmm/ci/uvmctl.py" --vsock vm "$@"; }
uc exec --timeout 400 -- /usr/bin/perl -e '$n = '"${1:-1024}"'; for (0..$n-1) { $m[$_] = pack("N", $_ * 2654435761 % 4294967296) x 262144 } $bad = 0; for (0..$n-1) { $bad++ if $m[$_] ne pack("N", $_ * 2654435761 % 4294967296) x 262144 } print "$n MB, $bad bad\n"'
uc exec -- /usr/bin/vm_stat | grep -E "free|wired|compressor"
uc exec -- /usr/sbin/sysctl hw.memsize vm.pages vm.page_free_count vm.page_free_target
