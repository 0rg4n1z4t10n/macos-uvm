# 3. A kernel of our own

24 and 25 December 2026. A detour that wasn't the product, and that explained most of what we learned.

## Why

Apple's `container` uses a Linux kernel with only the drivers it needs. Apple publishes the source of the macOS kernel, XNU, so the question was whether a kernel of our own could be faster. The owner added the pointers: Apple's debug kits, PureDarwin, blacktop's build scripts.

## What we saw

- **It builds unchanged.** XNU 11417.140.69, the tag behind macOS 15.8.3, builds in about 7 minutes on a Mac. Two functions had to be added for Apple's closed drivers. One structure differs from what those drivers expect, and is 32 bytes long in ours.
- **It boots.** At 04:05 on 24 December it started recovery up to our shell: 43.1, 40.7 and 41.9 s against 43.6, 43.6 and 60.7 with Apple's (`106.log` on 51498685485-kernel). It is not clearly faster: the last round's 60.7 s has no known reason.
- **The public source isn't Apple's kernel.** Apple's build is newer (11417.140.69.713.47), is built with link-time optimization, and holds functions that the source lacks. One of them caused the long stop of [chapter 2](02-direct-boot.md).
- **On the direct boot it was 1 to 2 s faster** than Apple's: 8.84 s against 10.28 (`440.log`), with one hang in five. Part of that came from the changes below, which Apple's kernel then got too.

## The kernel on Linux

GitHub has many Linux machines and few Macs. Our own kernel holds nothing of Apple's closed parts, so it may run there.

- **44 headers of Apple's corecrypto stood in the way.** They come with XNU's source and forbid passing them on. Replacements were written. They were written with Apple's at hand, so a comparison followed later; four pieces were then written anew (not built with a kernel yet).
- **It ran on Linux at 06:53** under emulation, and with KVM on GitHub's runners at 07:36, up to a small first program of ours.
- **What Linux could and couldn't tell.** Differences between two kernels showed clearly there: 20 of 20 rounds for one change. Times didn't carry over. On GitHub's Macs nearly all time goes into stops of the VM, at 70 to 130 µs each, and under KVM a stop costs a small part of that.

## What it found for Apple's kernel

Each cost was first seen in the source, then changed in our kernel, then done to Apple's kernel in memory without rebuilding it.

| Found | Gain in our kernel | How Apple's kernel got it |
|---|---|---|
| Serial output one character at a time | 2.2 s to process 1, 3.7 s to the shell | not possible; the line was made silent instead |
| A 56-byte record for each page of memory, all at the start | with the next one 444 to 189 ms on Linux | boot arguments `delay_above_gb`, `max_valid_dma_addr` |
| 48 MB of its own tables zeroed, though a new VM's memory is zero | see above | one byte changed in the loaded copy |
| The symbol table given back page by page, with a message to all processors each time | 0.7 s on that path | `keepsyms=1`, later leaving the table out |

**A rare crash in Apple's published source.** The kernel makes a page shared with all programs, and a timer interrupt right after can write to it before it is there: 13 of 6,336 crowded starts under KVM. The VMM now does that first write itself; 0 of 5,952 with it. On a Mac the forced case failed without the change and started with it (`129.log`, session 129). It does not explain our other rare crashes: none of the six in our logs fits it.

## Publishing

With the headers replaced, and after the owner's go-ahead, four test kernels were published on 24 December with source and notices (`test-kernel-c66f7c58050d`). Kernels built on Macs with Apple's debug kit stay private.

## Older kernels

The same loader starts XNU 10.9.5, 10.13.6, 10.15.7, 11.7, 12.7, 13.6 and 14.6 from public source on Linux: 976 of 976 starts (run 51753705709). That prepared [chapter 7](07-older-macos.md) without a single Mac.

Sources: [vmm/kernel/README.md](../../../vmm/kernel/README.md), [GAINS.md](../../../vmm/kernel/GAINS.md), `vmm/kernel/linux/` on `claude/project-thread-iwph1p`, [licences.md](../../licences.md).
