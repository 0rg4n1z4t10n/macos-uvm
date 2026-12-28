# Asking about every instruction before the first start

*Intel macOS on Apple silicon, 28 December 2026*

Apple's own kernels may run only on Macs, and the Mac that we test on is busy. So we wanted to know beforehand what our translator would stumble over, from the files alone.

`covers.py` takes every instruction in every program of a file, a kernel with all its drivers or a whole disk, and asks the engine to translate it and our interpreter to decode it. Nothing of the guest runs, and what comes out is names of instructions with their counts.

| Recovery of | Instructions in the kernel and its drivers | Unknown, without AVX-512 |
|---|---|---|
| 10.15.7 | 8,076,511 | 24 |
| 10.14.6 | 7,959,316 | 47 |
| 10.13.6 | 7,860,886 | 72 |

- **AVX-512** is there in thousands, in graphics drivers, but only for processors that say they have it. Ours doesn't.
- **Most of the rest** is asked for only on processors that announce it (`rdseed`, `invpcid`, `verw`), or is data that looks like code.
- **What was really missing:** the old floating point unit's functions. The engine hands `fpatan`, `fyl2xp1`, `f2xm1`, `fptan` and `fsincos` back, and our interpreter didn't have them either. Kernel drivers and one library in ten of the system use them, so sooner or later a program would have stopped the VM.
  We wrote them (`vmm/hv/arm64/x87.c`): 126 bits inside, rounded once, compared with an Intel processor on 16 million random numbers. About 4 % differ in the last bit, which Intel leaves open.
- **`lar`, `lsl`, `verr`, `verw`, `ffreep`** were missing too, and an instruction that the guest's processor doesn't have now raises its fault instead of stopping the VM.

**A trap on the way:** libraries in Apple's shared cache carry file positions that count from the cache's start, not from their own. Counted from their own, the first list was full of nonsense. The address of a section, less that of its segment, is right in both.
