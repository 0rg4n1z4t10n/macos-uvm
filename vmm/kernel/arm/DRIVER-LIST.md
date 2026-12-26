# What is left to keep of an Apple silicon kernel's start

Kernel 27.3.1 (26C91). Read on Linux with `study.sh`; nothing here was run on a Mac. Times are from the boot test's reports (M5 Max, high power).

**The prepared kernel is kept already.** `arm64-boot-test/` places it once and maps it copy on write. What is left is in one place: the kernel reads its list of drivers at every start. The list can be shortened once, in the shared file. Expected gain: 22 to 29 ms of about 141 ms to the first command. This is an estimate, not a measurement.

**Built since:** `short-list.patch`, for `arm64-boot-test/` at 29d3fc08. It passes its tests on Linux with the kernels of all 69 builds from macOS 12.0.1 to 27.3.1 (run 52020222586). No start with it on a Mac yet. It leaves less out than the table below: 659,753 bytes for 27.3.1, because small descriptions stay.

## Where the time goes

| Part | ms |
|---|---|
| Until the kernel is entered | 6 to 9 |
| Entry to its first text, sliding and signing pointers included | 3.7 to 3.8 |
| Page tables | 2.1 to 2.3 |
| Start of the scheduler | 6.7 to 6.9 |
| "iBoot version" to "vm: creating swapout thread" | 36 to 37 (59 in low power) |
| First program | about 99 to 103 |
| First command answered | 140 to 143 |

The code and the profiles say that the 36 ms block is mostly the reading of the driver list. The log is silent inside the block, so other work in it can't be ruled out.

## The list

| | Bytes | Tags |
|---|---|---|
| Apple's | 3,266,479 | 84,493 |
| Without keys that the kernel doesn't read | 2,429,999 | 75,932 |
| Also without descriptions for USB, Bluetooth and Apple's own hardware | 587,638 | 18,649 |

All 238 drivers and the general keyboard and mouse descriptions are still in the last one. AppleTopCaseDriverV2, for built-in keyboards and trackpads, is 1,649,425 bytes of Apple's list. `kctrim.c`, written for Intel, reads this list unchanged.

The estimate assumes that 75 to 100 % of the block is this list and that its time follows the number of tags. The last row also leaves out descriptions that wait for AppleARMIODevice (about 20 KB); a VM may need those, so they stay in at first.

## Proposal

1. One shared file for all VMs of a macOS version, with the shortened list. Command-only and window VMs should be able to share it; a boot has to confirm that.
2. No file per set of settings. Writing a VM's own values (machine ID, seed, device tree, boot arguments) takes about 0.5 ms, so a file would save almost nothing and could be picked wrongly.
3. The file's name covers all that its content depends on: Apple's kernel, what was left out, our code's version, the patches in it. A switch leaves the list whole.
4. The mapping stays private, so no VM can change the file.

Not recommended:

- Keeping the objects that the kernel makes from the list: that is memory of a booted kernel.
- Working out the pointers ahead: at most 3 ms, and every VM would need the same kernel address and signing keys.

A description left out by mistake shows as a missing device or a stuck start. Linux can test the file, its name and that it can't be written to. Whether a VM starts with it, and the real gain, need a Mac.

On a physical Intel Mac the kept kernel would probably save 0.04 to 0.2 s at most, inferred from the copying it saves and untested, so it stays off there.
