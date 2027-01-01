# Code that fits any address

29 December 2026. Building C programs in an Intel guest on Apple silicon.

macOS puts a program at a new random address each time it starts. For a translator that is the worst case: a compiler that runs 24 times is 24 different programs. With
fixed addresses our build took 5 s, with Apple's random ones 11.5. Rosetta doesn't have this trouble. It translates a file once, into code that fits any address.

Our engine writes a program's addresses into its translations as constants. So we asked how many such places there are. Few: numbers computed from the program counter, and
jumps to the engine's own helpers. Everything else is the same at any address. Now the first translation of a block is kept with a list of those places. When the same
bytes turn up elsewhere, the words are copied, the places filled in, and the ways out written anew.

How do we know that a copy is right? A switch makes the engine translate each block after all and compare the two. On the M5 Max that was 6.4 million blocks without one
difference. It wasn't zero at once: 173,315 differed the first time, all at the end of a page, where a block may go on into the next page or not. Both forms were right,
but "right as well" is no test, so such blocks are left out.

Then the copies went into a file, for the kernel and the libraries too. It is mapped and not read, and a page's first block brings all others of the page.

| Three builds, one M5 Max | Before | After |
|---|---|---|
| One file at a time, addresses drawn for each program | 11.5 s | 6.9 s |
| Four at a time | 8.8 s | 4.3 s |
| One at a time, addresses drawn once for each start of the VM | 12 s | 4.5 s |
| Four at a time | 9 s | 1.4 s |

The second pair is the guest's side of the same idea. The kernel's one draw per program becomes one per start of the VM: still nothing that anybody can foresee, but the
same for all programs of that VM, so their translations are shared like any others.
