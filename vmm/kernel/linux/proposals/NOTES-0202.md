# 0202: not zeroing memory that is already zero

`pmap_init()` allocates its tables, 50 MB in a 4 GB VM, and zeroes them. In a VM that starts without firmware those pages
have never been written to, so the zeroing only costs time and makes the host provide 50 MB.

## Our own kernel

`0202-*.patch` skips it when `/chosen/uvm-fresh-memory` is 1 in the device tree. Only the VMM can say that.

| `fresh_memory=` | Property there | Property missing |
|---|---|---|
| not given, or 1 | not zeroed | zeroed |
| 0 | zeroed | zeroed |
| 2 | counts the pages that weren't zero, prints the number, zeroes those | the same |

What the property promises: every range of the memory map that the hand-over calls free (type 7) reads as zero. In
uvm-vmm that holds: `kcboot()` writes only between `kaddr` and the end of its own tables, none of that is type 7,
and a restart of the guest ends the VMM. `0202-kcboot.diff` adds the property. It has to go again if guest memory is ever reused.
boot.efi never sets it, so a start through firmware always zeroes.

## A kernel that isn't rebuilt

The public source (`osfmk/x86_64/pmap.c`, `pmap_init()`) asks for the tables with constant flags:
`KMA_NOFAIL | KMA_ZERO | KMA_KOBJECT | KMA_PERMANENT`, which is `0x200181`. `KMA_ZERO` is `0x80`. In our build the flags are the
fourth argument of a direct call, so the place reads

    b9 81 01 20 00    movl $0x200181, %ecx
    e8 .. .. .. ..    callq kmem_alloc_guard_internal

and changing `81` to `01` has the whole effect of 0202. `skip-zeroing.py` does this to our own unmodified kernel: in
emulation at 4 GB it saves about 70 ms and 48 MB, as much as 0202, and the memory test passes.

To do the same to a kernel in guest memory, after loading and before the first instruction:

1. Find `_pmap_init` in the collection's symbol table, and the next symbol after it as the end.
2. Look for `b9 81 01 20 00 e8` between the two. Go on only if it's there exactly once.
3. Change the one byte. Print that it was done, or why not.

What keeps it safe:

- Do it in `kcboot()`, nowhere else. The kernel can't check here whether memory is fresh, so the VMM has to know.
- No match, two matches or no symbol mean no change. The kernel then zeroes as always.
- Tie it to the kernel version it was tried with. Another compiler may put the flags elsewhere, for example with
  `pmap_init` inlined into its caller, and other sources may use other values.
- The file on disk stays as it is. Whether anything in a stock system checks the kernel's text after the start is not
  known from the public source.
- Try it first with a count: our kernel with `fresh_memory=2` in the same VMM has to print 0 pages.

This comes from the public source and our own build only. Whether Apple's binary has the symbol and the same
bytes has to be looked up on a Mac.
