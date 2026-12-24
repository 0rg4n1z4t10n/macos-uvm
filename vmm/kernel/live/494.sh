# Apple's shipped collection: a smaller page table hash and fewer buffer headers (settings.sh: hash, nbuf), rounds 1 and 2 of 4, and one
# boot of hash with 2.5 GB of memory filled and read back. The stages "memory" and "root disk" say more than the total.
. "$GITHUB_WORKSPACE/vmm/kernel/direct.sh"; . "$K/settings.sh"
round 41 best hash nbuf; round 42 best hash nbuf; averages best hash nbuf
try hash 45 && "$K/memtest.sh" 2500; "$B/vm-down.sh"
