# What each piece of the fast boot is worth: standin2

11 of 11 Macs' work is in. Seconds from the start of the VMM to the first command's answer. The range holds the middle value
in 90 of 100 re-drawn samples; where it includes 0 the effect isn't clear.

## Turned off one at a time

- The finished set: 0.56 s (0.53 to 0.59, 6 boots)
- The same on an APFS disk (reference of the last five): 0.59 s (0.59 to 0.59, 2 boots)

| Entry | Piece | Slower without it, s | Range | Of the boot | Slower in | Network, s | Counts |
|---|---|---|---|---|---|---|---|
| 12 | Direct kernel boot, not the best firmware | +1.23 | +1.23 to +1.23 | 68% | 1 of 1 | +0.00 | too few boots |
| 4 | Our own process 1, not launchd | +0.50 | +0.50 to +0.50 | 46% | 1 of 1 | +0.00 | too few boots |
| 28 | Page records in 16 MB steps | +0.16 | +0.16 to +0.16 | 23% | 1 of 1 | +0.00 | too few boots |
| 6 | Silent serial line | +0.15 | +0.15 to +0.15 | 21% | 1 of 1 | +0.00 | too few boots |
| 17 | Real-time timer thread | +0.15 | +0.15 to +0.15 | 21% | 1 of 1 | +0.00 | too few boots |
| 10 | Library cache unpacked, with 11 | +0.12 | +0.12 to +0.12 | 17% | 1 of 1 | +0.00 | too few boots |
| 20 | Page records set up later | +0.10 | +0.10 to +0.10 | 14% | 1 of 1 | +0.00 | too few boots |
| 23 | Shorter driver list | +0.09 | +0.09 to +0.09 | 13% | 1 of 1 | +0.00 | too few boots |
| 22 | No zeroing of zeros | +0.08 | +0.08 to +0.08 | 13% | 1 of 1 | +0.00 | too few boots |
| 30 | HFS+ root disk | +0.08 | +0.08 to +0.08 | 12% | 1 of 1 | +0.00 | too few boots |
| 27 | Process 1 without libraries | +0.08 | +0.08 to +0.08 | 12% | 1 of 1 | +0.00 | too few boots |
| 19 | Disks on virtio | +0.08 | +0.08 to +0.08 | 13% | 1 of 1 | +0.00 | too few boots |
| 21 | Symbol table kept (keepsyms) | +0.06 | +0.06 to +0.06 | 10% | 1 of 1 | +0.00 | too few boots |
| 29 | Last page records after 5 s | +0.05 | +0.05 to +0.05 | 9% | 1 of 1 | +0.00 | too few boots |
| 11 | Smaller cache signature | +0.04 | +0.04 to +0.04 | 6% | 1 of 1 | +0.00 | too few boots |
| 24 | Processors made first | +0.04 | +0.04 to +0.04 | 6% | 1 of 1 | +0.00 | too few boots |
| 32 | 4 processors, not 2 | +0.03 | +0.03 to +0.03 | 4% | 1 of 1 | +0.00 | too few boots |
| 32 | 4 GB of memory, not 2 | +0.01 | +0.01 to +0.01 | 2% | 1 of 1 | +0.00 | too few boots |
| 26 | Boot flags 0x49 | +0.00 | +0.00 to +0.00 | 0% | 0 of 1 | +0.00 | too few boots |
| 14 | Network card named by our program | -0.01 | -0.01 to -0.01 | -2% | 0 of 1 | +5.60 | too few boots |

## Added one by one, in the order they came

Each step is compared with the one before it on the same Mac, before and after in turns. The running time starts at the first step's middle
value and goes down by each step's saving, so it isn't a time that one Mac showed.

| Entry | Step | Saves, s | Range | Faster in | Time after it, s | Boots seen, s |
|---|---|---|---|---|---|---|
| | Recovery as it was | | | | 4.16 | 4.16 (4.16 to 4.16, 2) |
| 7 | Trimmed firmware | 0.60 | 0.60 to 0.60 | 2 of 2 | 3.56 | 3.56 (3.56 to 3.56, 2) |
| 9 | The VMM's own SMC | 0.05 | 0.05 to 0.05 | 2 of 2 | 3.51 | 3.51 (3.51 to 3.51, 2) |
| 5 | No screen | 0.20 | 0.20 to 0.20 | 2 of 2 | 3.31 | 3.31 (3.31 to 3.31, 3) |
| 4 | Our own process 1 | 1.14 | 1.14 to 1.14 | 2 of 2 | 2.17 | 2.17 (2.17 to 2.17, 2) |
| 6 | Silent serial line | 0.15 | 0.15 to 0.15 | 2 of 2 | 2.02 | 2.02 (2.02 to 2.02, 2) |
| 10 | Library cache unpacked | 0.08 | 0.08 to 0.08 | 2 of 2 | 1.94 | 1.94 (1.94 to 1.94, 3) |
| 12 | Direct kernel boot | 0.48 | 0.32 to 0.65 | 2 of 2 | 1.46 | 1.46 (1.29 to 1.62, 2) |
| 14 | Network card named by our program | 0.16 | -0.01 to 0.33 | 1 of 2 | 1.29 | 1.29 (1.29 to 1.30, 2) |
| 11 | Smaller cache signature | 0.03 | 0.02 to 0.03 | 2 of 2 | 1.27 | 1.24 (1.23 to 1.27, 3) |
| 19 | Disks on virtio | 0.06 | 0.03 to 0.09 | 2 of 2 | 1.21 | 1.17 (1.15 to 1.20, 2) |
| 20 | Page records set up later | 0.14 | 0.12 to 0.17 | 2 of 2 | 1.06 | 1.03 (1.03 to 1.03, 2) |
| 21 | Symbol table kept (keepsyms) | 0.07 | 0.07 to 0.07 | 2 of 2 | 0.99 | 0.98 (0.96 to 1.00, 3) |
| 22 | No zeroing of zeros | 0.10 | 0.09 to 0.11 | 2 of 2 | 0.89 | 0.89 (0.89 to 0.89, 2) |
| 27 | Process 1 without libraries | 0.08 | 0.06 to 0.09 | 2 of 2 | 0.82 | 0.81 (0.80 to 0.83, 2) |
| 26 | Boot flags 0x49 | 0.01 | 0.00 to 0.03 | 1 of 2 | 0.80 | 0.81 (0.80 to 0.81, 3) |
| 23 | Shorter driver list | 0.10 | 0.10 to 0.10 | 2 of 2 | 0.70 | 0.71 (0.71 to 0.71, 2) |
| 28 | Page records in 16 MB steps | 0.00 | -0.03 to 0.04 | 1 of 2 | 0.70 | 0.71 (0.67 to 0.74, 2) |
| 29 | Last page records after 5 s | 0.09 | 0.05 to 0.12 | 2 of 2 | 0.61 | 0.66 (0.62 to 0.67, 5) |
| 30 | HFS+ root disk | 0.06 | 0.06 to 0.06 | 4 of 4 | 0.55 | 0.61 (0.60 to 0.61, 3) |

## Not in these tables

- No screen on the direct boot (entry 5): `direct-boot.sh` can't add a framebuffer; measured on the firmware path only
- vmnet started beside the VM (entry 15): needs a switch for the old order in the VMM's network code
- Disk says it is an SSD (entry 16): needs one in `pci_ahci.c`; it matters only with AHCI, so on the firmware path
- Timers not woken when moved back (entry 17): part of the timer code; only the real-time thread has a switch
- Guest memory lined up with 2 MB pages (entry 18): needs one in `vmm_mem.c`
- Masked interrupt lines and SMC keys read ahead (entry 25): needs one each in the VMM's IOAPIC and SMC code
- Early start of our shell (entry 3): starts the serial shell, not the agent that the times come from; replaced by our process 1
- Machine ID and settings store (entry 13): no boot without them

## The Macs

First touch of 1 GB, filling it, 300 million multiply-adds and reading 512 MB, in ms, before and after the starts.

| Block | Mac | Before | After |
|---|---|---|---|
| off1s1 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| off1i1 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| off1s3 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| off1s2 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| add1-1 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| add1-2 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| add1-3 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| add1-4 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| add1-5 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| add1-6 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
| add1-7 | macOS 8a8d732 | 500 40 570 700 | 500 40 570 700 |
