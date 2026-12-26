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
- `hv_vm_map` takes such a block only whole and lined up with 2 MB in the guest's memory; anything else is `0xfae94001`, and after one refusal it refuses other memory at that place too (`536`, `538`, `539.log` on `vmm-logs/51723313648-kernel`). Mapping it without rights first and splitting it then most likely lost a Mac (`539-lost3.log`).
- What works: a second mapping of the block through `mach_make_memory_entry_64` and `mach_vm_map`. It doesn't carry the mark of a large page, so `hv_vm_map` takes it anywhere, 1 MB off as well, and the guest may use it as program memory if the block was `mprotect`ed to read, write and execute before.

## Where the Mac takes them from

- `cpm_allocate` looks for 2 MB in a row that it can empty. Memory that is wired anywhere in them rules them out, so a Mac has fewer the longer it runs. GitHub's Macs gave 512 or more right after their start, 363 in their first VM, 288 and then 220 after some 30 minutes with 90 % of the memory free, and 104 to 125 after 40 minutes. `purge` doesn't bring them back (`541.log`).
- A search that finds none takes 0.8 to 0.9 s and holds up the VM. That's one reason why the VMM doesn't look for them itself any more.
- One block takes 0.4 ms to find, and some 2 to 3 ms more when Anka hasn't given the Mac that memory yet.

## The settings, all in `vmm/hv/src/lib/vmm/vmm_mem.c`

| Setting | What it does | Why |
|---|---|---|
| `UVM_VMM_MEM_KEEPER=1` | Guest memory comes from `uvm-mem MB` in blocks of 2 MB, each asked for at the first use of anything in it, 1 MB off the multiples of 2 MB, so with 512 small entries. `uvm-mem` takes them once and lends them to one VM after the other. Without `uvm-mem`, or once it has none left, plain memory | A start uses some 19,500 pages, and they lie in 72 blocks (`pages-new.txt` on `vmm-logs/51687036025-kernel`). The Mac has 2 MB pages only early, and finding one takes longer than using it |
| `UVM_VMM_MEM_CHECK=1` | A test: the VMM looks through each block from `uvm-mem` before the guest gets it, and says how many weren't empty | `vm_to_vm` in `vmm/kernel/trace.sh`: is what one VM left gone for the next? |

Tried and taken out of the code on 25 December (last in `acb20dba`):

| Setting | What it did | Why it went |
|---|---|---|
| `UVM_VMM_MEM=blocks` | The VMM took its own 2 MB pages | They run out on a Mac in use, and two Macs were lost in such rounds (`543`, `548`) |
| `UVM_VMM_MEM=large` | One large entry for each | Each trial lost its Mac |
| `UVM_VMM_MEM_REST=MS` | All other blocks from MS after the start on | No clear gain (`548`) |
| `UVM_VMM_MEM_LIST=FILE` | Two threads made the blocks of the start before ahead | Slower: 3.0, 4.9 and 3.6 s to the first command against 0.97, 0.96 and 1.39 without (`543-lost4.log`) |

What they cost: a VM's memory is wired on the host, and a page used alone takes 2 MB. A physical Mac needs 0.005 ms a page (estimate), and gains little. So they are for Macs that are VMs.

## What it brings

On GitHub's Intel Macs, from the VMM's start to the first command's answer, starts in turns. `new` is what `direct-boot.sh` does today. "Quick" and "average" are 36 and 42 to 44 ms in `hostspeed.c`; slow is 44 and more.

| Mac | `new`, s | With 2 MB pages, s | Log on `vmm-logs/51723313648-kernel` |
|---|---|---|---|
| **Slow (46 ms)**, `uvm-mem` as it would be merged | 4.37, 5.08, 10.85, 3.43, 4.73 (median 4.73) | 1.76, 1.91, 2.60, 1.49, 1.76 (median 1.76) | `554.log` on `vmm-logs/51785132709-kernel` |
| The same Mac, waiting for a layer with the Mac's clang (the starts of the fixed job) | 2.83, 2.20 | 6.43, 1.74 | the same. Of the 6.43 s, 2.44 are our VMM's, see below |
| Average (43 ms), `uvm-mem` as it would be merged, each block looked through before its use | | 2.39, 1.24, 1.18, 1.58, 1.43, 1.46, 1.37 (median 1.43); two more with `uvm-mem-dirty` 1.93, 1.71 | `555.log`, same run, next Mac |
| The same Mac, no `uvm-mem`; one that ended after the start; one that never answers | 2.68 | 1.53; 4.57, of it 0.61 waiting | `555.log`, `keeper_gone` |
| The same Mac, `uvm-mem` with only 474 MB, VMMs killed one after the other, blocks looked through | | 4.16, 3.03, 4.41, 2.71 (median 3.60) | `556.log` |
| Quick, the VMM's own blocks | 1.73, 1.88, 1.86 | 0.97, 0.96, 1.39 | `543-lost4.log` |
| Average, `uvm-mem` | 2.24, 2.14, 2.39 | 1.16, 1.00, 1.06 | `543.log` |
| Quick to average, `uvm-mem`, no `new` beside it | | 0.92, 1.15, 1.17, 1.23, 1.33, 1.38, 1.57, 1.80, 1.86, 1.96 (median 1.36) | `546.log` |
| Quick, `uvm-mem` | | 1.07, 1.18, 1.53, 1.59, 1.75 (median 1.53) | `549.log` |
| Average (43 ms), `uvm-mem` | | 1.23, 1.24, 1.30, 1.41, 1.43, 1.57, 1.76, 1.88, 2.47 (median 1.43) | `551.log`, other run |
| Quick, `uvm-mem`, with and without the kernel's first time from us and `trim` | | 0.76 to 2.63, 15 starts, median 0.95 | `552.log`, other run |
| Quick to average, the VMM's own blocks | 2.22, 2.38 | 1.10, 1.75 | `548.log`, cut off |
| The same, all other blocks from 0.5 s on (`rest500`) | | 1.80, 1.00, 1.33 | `548.log` |

The ten of `546` were meant to compare two settings, but the change found no place in Apple's kernel, so all ten are the same start. Their two halves have medians of 1.23 and 1.57 s: with five starts each, a difference of 0.3 s means nothing.

Three Macs were lost in 100 VM starts with `uvm-mem` (`543`, `544`, `546`, `549`, `551` and `552` on `vmm-logs/51777344050-kernel`, `554` to `556` on `vmm-logs/51785132709-kernel`, `001` to `003` on `vmm-logs/51799265674-kernel26`): after 17, 16 and 16 VMs of their sessions, with and without `uvm-mem`. The third went while a VM started whose `uvm-mem` was stopped on purpose; the next Mac did the same start without trouble. That fits what the other sessions show since: a Mac of GitHub's wears out by VM starts, most between the 15th and the 20th, with or without `uvm-mem` (`docs/silent-macs.md` on `claude/host-base-i8co8m`). Sessions now move to a new Mac after 12.

The start of 6.43 s: 2.03 s went by until the kernel was in memory, against 0.11 to 0.26 s in the starts looked at beside it, and everything after it was slow too (0.31 s to prepare the kernel, 0.05 otherwise). It came right after the test had written its layer disk, when macOS had thrown files out of memory and written others.
That may have been the kernel's file coming from the disk, or memory: the log can't tell. `uvm-mem` had blocks left (it ran out in the job, after 810 MB), and no wait for it ran into its limit of one second; shorter waits weren't logged. Now each over 20 ms is, and kcboot says how long memory and file took.
The first start of `556` had a like delay, 1.33 s until the kernel was in memory. There it was memory, 4,376 ms over four threads against 138 to 420 in the other starts, and 28 ms for the file. No answer of `uvm-mem` took over 20 ms, so the time went into the blocks' first use by the VMM, most likely while it looked through them, which a start without the test doesn't do. Why it was so slow just then isn't known.

### On Macs with macOS 26

macOS 26.7.3, all starts of `vmm-logs/51799265674-kernel26`, two Macs, not in turns:

| | First command, s |
|---|---|
| Plain memory, first Mac | 4.19, 3.71 |
| Plain memory, second Mac | 5.06, 6.49, 4.99, 4.92, 5.16, 7.42, 3.90 (median 5.06) |
| `uvm-mem` with 170 to 194 MB, first Mac, blocks looked through | 1.64, 1.52, 2.22, 2.10, 3.18, 2.50, 2.57, 3.19, 1.64, 1.73, 2.05, 1.80, 2.13 (median 2.10) |
| `uvm-mem` with 88 MB (first Mac), with 18 MB (second) | 2.88; 6.64 |
| `uvm-mem` that never answers, second Mac | 4.08, of it 0.5 waiting |

- `uvm-mem` works there, and a start gains as on macOS 15 when it gets enough for one, some 170 MB.
- But it got little: asked for 1,536 MB some ten minutes after the Mac's start, it found 184, 194 and 170 MB, later 88 twice. The second Mac gave 18 and 20 MB, then none. Making the test's disk had just filled the memory with files (16 MB free at 15:04 and 15:05, `memory.txt`), which leaves few 2 MB pages. macOS 15 gave 474 to 904 MB in the same test.
  So six starts that were meant to compare with and without (`t1` to `t3`) all ran on plain memory: `uvm-mem` had ended, as it had no block. They stand in the table as such.
- Whether it gets more when it starts with the Mac hasn't been tried. Until then: no promise of a gain for macOS 26.

One fixed job (`job` in `trace.sh`): 1,000 MB used for the first time, then 12 C files compiled and linked with the Mac's own clang from a layer.

| Mac | `new`, s | With 2 MB pages, s | Log |
|---|---|---|---|
| **Slow (46 ms)**, `uvm-mem` with only 810 MB | 44.9, 42.2 | 40.9, 26.5 | `554.log`, as above |
| of it the 1,000 MB | 40.8, 36.7 | 32.5, 21.4 | |
| Average, `uvm-mem` | 62.5, 45.9 | 23.5, 25.7, 15.2 | `543.log` |
| Quick, `uvm-mem` (the first without its clearing) | | 25.3, 18.3 | `549.log` |
| of the average Mac's the 1,000 MB | 51.4, 39.8 | 12.7, 19.6, 8.5 | |
| Quick, in use for 25 minutes and more, the VMM's own blocks and `UVM_VMM_MEM_LIST` | 26.7, 26.7 | 36.3, 35.2, 37.5 | `542.log`: the pages had run out. All five without the compile, which failed |

- 8 to 19 s for 1,000 MB are still far from the 0.5 s of a program without a VM. Our VM isn't stopped for each 4 KB any more, but Anka has tables of its own for a VM inside its VM and most likely fills them 4 KB at a time: about 0.03 to 0.08 ms a page.
- In `542` the start itself took 12.6 to 15.8 s with the VMM's own blocks and the list, against 1.9 to 2.4: some 105 to 125 pages were left, and the VMM went on looking for more, most of a second each time.
  Since then it uses plain memory after the first search in vain. Not tried on a used Mac: `548` lost its Mac in round 3, as `543` did in round 4, both in rounds where VMs took their own blocks. No more starts of that kind are planned.
- Large entries could end that too. The two trials with them lost their Macs (24 December, and `545`), so they're out.
- `uvm-mem` got 830 blocks (1.6 GB) in 2.2 s on a Mac that had been up for some minutes. It clears 1.2 GB in 2.7 s, and a VM that starts meanwhile starts slower (2.60 s instead of some 1.3 with a layer).

## uvm-mem and the isolation between VMs

`vmm/hv/keeper/uvm-mem.c`, `vmm/hv/src/lib/vmm/vmm_keeper.c`.

- It holds memory and nothing else: no VM, no processor, no guest state. Each job still gets a new VM.
- It lends each block to one process at a time. It takes a block back only when macOS says that this process has exited, which it does after all its threads are gone, so no processor of the old VM can still write.
- Then it clears the block, and only then can another VM get it. The next VM finds zeroes, as in new memory.
- It answers only root and its own user, and it passes a right to that one block, not to its own memory.
- The test is `vmm/hv/tests/kept.c`, on a Mac: a process fills all blocks with four threads, is killed while they write, and the next one, started at once, looks for anything but zeroes. Passed on 25 December (`547` and `549`): 13 rounds of up to 522 blocks, 3 of them in `549` after a process or after a VM that had filled 1,000 MB, found only zeroes. The counter-check with a `uvm-mem` that doesn't clear (`build/uvm-mem-dirty`) was caught both times: 528 of 528 blocks not empty after a process, 528 of 530 after a VM.
- From VM to VM (`551.log` on `vmm-logs/51777344050-kernel`, `vm_to_vm`): seven VMs in a row, each filling 1,000 MB, and the VMM of the next looked through every block before its guest got it. 3,118 blocks in six rounds, none with anything in it. The counter-check with `uvm-mem-dirty` found 620 of 625.
  Two of the VMs were powered off about 3 s into filling, after 269 and 345 blocks; what they left was looked for by the next one, which took 628 and 627. One VM started right after the one before, most likely while `uvm-mem` still cleared.
  Up to 63 blocks of the second one stopped weren't handed out again.
- The same with the code as it would be merged (`555.log` on `vmm-logs/51785132709-kernel`): 2,304 blocks in six rounds, none with anything in it, among them all 452 after each of the two VMs that were stopped while they filled memory. `uvm-mem-dirty`: 451 of 452.
- VMMs ended by SIGKILL while their VMs filled memory (`556.log`, `kill_rounds`): three in a row, each gone within a second, and the next VM found 0 of 202, 0 of 176 and 0 of 237 blocks not empty. `uvm-mem` held 237 and lends the first free ones: after the first and the third kill the next VM saw all that the killed one had had (160 and 192), after the second 176 of 224, the rest one VM later.
- On macOS 26 (`001.log` and `002.log` on `vmm-logs/51799265674-kernel26`) the same tests passed: 582 blocks in six rounds from VM to VM and 255 after three kills, none with anything in it; every block was looked through each time. `uvm-mem-dirty`: 91 of 92.
- What is left: the memory stays wired as long as `uvm-mem` runs, VM or not.

## What `uvm` has to do

None of this is written yet. What is marked "tried" is what the tests here do; the rest follows from the code.

**Starting it**

- Off unless the owner of the Mac asks for it with an amount, as in `memory held for VMs: 2 GB`. A setting of the Mac, not of an image or a VM.
- `uvm-mem MB`, as the same user as the VMMs. VMs with a network card of their own run as root (`NET=1`), and then `uvm-mem` has to as well: it serves root and its own user only.
- The VMM finds it by the Mach service `macos-uvm.memory`, so both need the same launchd domain. Tried: both with `sudo` from one login session. For a build machine that starts VMs from a daemon, `uvm-mem` belongs in a launchd job in `/Library/LaunchDaemons` with `MachServices` `macos-uvm.memory`. The code takes the service from launchd if it is offered, but this hasn't been tried.
- Early: right after the Mac has started, at best. Finding 1.4 GB took 2 to 23 s on GitHub's Macs, and an old one has few 2 MB pages left. It's ready when it prints `uvm-mem: ready`. A VM that starts before that uses plain memory and says so.
- `UVM_VMM_MEM_KEEPER=1` in the environment of each VMM.

**How much**

- What it got can be less than what was asked for. `uvm-mem: 710 blocks of 2 MB in 23185 ms` is 1,420 MB, and that's the figure to show, not the one in the setting.
- A start needs some 130 MB, a job as much as it fills. What a VM uses beyond it is plain memory, so a small amount helps too. For one VM at a time, as much as a usual job fills. More than half of the Mac's memory isn't sensible, as nobody else can have it.
- Two VMs at the same time share it, first come, first served. (By the code; tried with one at a time.)

**Seeing it**

- Its output: the blocks it got, and after each VM how many came back and how long the clearing took. It can't be asked for its state; if `uvm` should show how much is lent, that's still to be written.
- For macOS it's wired memory: Activity Monitor counts it under "Wired Memory", all of it from the start, lent or not.

**Freeing it**

- SIGTERM ends `uvm-mem`, and the Mac has what isn't lent back at once. What a running VM has stays with this VM until it ends, then macOS takes it back and clears it itself before anyone else gets it. Tried with a running VM: it kept its 384 MB, filled 600 MB more without a wrong page, and took plain memory for it (`555`).
- When the owner turns the setting off, `uvm` ends it. Smaller or larger: end it and start it again, best with no VM running.
- If it ends by itself, VMs go on with plain memory. Starting it again later gets fewer blocks.

**When the Mac runs short of memory**

- `uvm-mem` gives nothing back by itself. Wired memory can't be compressed or swapped, so everything else on the Mac has that much less: macOS compresses and swaps the other programs earlier, and may end some.
- It takes all it's asked for as long as macOS finds 2 MB pages, without looking at what the others need. So `uvm` should refuse amounts that leave the Mac less than its VMs and macOS need, 4 GB beside the VMs for example.
- A VM waits for `uvm-mem` half a second in all (`PATIENCE` in `vmm_keeper.c`; answers within 20 ms don't count), then takes plain memory for the rest of its life and says so. Tried with a stopped `uvm-mem`: 0.6 s. Until 25 December, 13:45 UTC it could wait one second for each 64 MB.
- A VM that finds no plain memory either is in the same place as any VM today.
- That's why it's for build machines and not a default. If it should ever run on a Mac that somebody works at, `uvm-mem` first has to listen for macOS's memory warnings and give back what isn't lent. Not written.
