# The first use of memory

On GitHub's Macs a job waits 40 to 60 s for each GB that it uses for the first time. This page says where the time goes and what helps.

## Where it goes

| 1 GB, one write to each 4 KB | ms | µs a page | |
|---|---|---|---|
| GitHub's Mac, a program without a VM, memory the Mac itself hasn't used yet | 2,739 | 10.5 | `535-lost1.log`, `vmm-logs/51723313648-kernel` |
| The same in 2 MB pages (`VM_FLAGS_SUPERPAGE_SIZE_2MB`) | 1,866 | 7.1 | same |
| A program in our VM there | 40,000 to 60,000 | 150 to 250 | `503.log`, `vmm-logs/51620132560-kernel` |
| GitHub's Linux, smallest guest under KVM (`vmm/kvm/fill.c`), 4 KB pages | 1,974 | 7.5 | vmm-linux run 51726464596 |
| The same, the host has used the memory before | 1,580 | 6.0 | same |
| 2 MB pages | 43 | 0.17 | same |
| 2 MB pages, used before | 6 | 0.02 | same |

- So finding the memory is a small part. The time goes into stopping the VM once for each 4 KB, on both systems. Only fewer stops help.
- GitHub's Macs are VMs of Anka (CPUID leaf 0x40000000 says `AKNAAKNAAKNA`). A stop of our VM goes through Anka's hypervisor to macOS and back, which makes it so dear: 0.1 ms and more, against 6 µs under KVM on Azure.
- The smallest possible guest (`hvbench mem`) can't be used to measure this there. It lost its Mac with ordinary memory, in its first row.

## What macOS does with 2 MB pages

From Apple's public source, macOS 15.6 (`osfmk/vm`, `osfmk/i386`):

- At a stop for a page of ordinary memory, `vm_fault` enters that one page into the guest's tables, whatever `hv_vm_map` was told.
- Memory from `VM_FLAGS_SUPERPAGE_SIZE_2MB` is one object for each 2 MB, contiguous in the Mac's memory. For such an object `vm_fault` enters the whole mapping at once (`pmap_map_block`).
- If the mapping begins at a multiple of 2 MB in the guest's memory, it becomes one large entry. Otherwise the same call writes 512 small ones. Both take one stop.
- Large entries are what the starts with `UVM_VMM_MEM=superpage` used on 24 December, and each lost its Mac. Small entries go through nothing new for Anka: its hypervisor sees the kind of table it sees today.

## UVM_VMM_MEM=blocks

`vmm/hv/src/lib/vmm/vmm_mem.c`. Guest memory is made in blocks of 2 MB, each at the first use of anything in it, 1 MB off the multiples of 2 MB. `large` is the same without the 1 MB, so with large entries.

- A start uses some 19,500 pages, and they lie in **72 blocks** (`pages-new.txt` on `vmm-logs/51687036025-kernel`), nearly the same ones each time.
- `UVM_VMM_MEM_LIST=FILE` keeps the list of blocks, and the next start has two threads make them ahead of the guest.
- What it costs: each block takes the Mac about 3.6 ms the first time (0.03 ms once Anka has given the memory), a VM's memory is wired on the host, and a page used alone takes 2 MB. So it is for Macs that are VMs. A physical Mac needs 0.005 ms a page (estimate), and gains little.
