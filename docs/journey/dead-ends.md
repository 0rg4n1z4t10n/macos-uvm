# Dead ends and wrong guesses

What led nowhere, and what we believed until something disproved it. Boot settings that were tried and dropped are in [boot-decisions.md](../boot-decisions.md), entries 35 and 36, with their logs; here are the ones that cost time or taught something.

## Ways given up

| Way | Why it was tried | Why it ended |
|---|---|---|
| Starting from a frozen, running VM | 2 to 5 s, the usual answer to slow starts | The owner turned it down within minutes: every start is a real one |
| Apple's Virtualization.framework for macOS on Intel | The least code of our own | It emulates only plain moves on device memory; the kernel uses other instructions (`bt`, `test`). Changing one only showed the next |
| Firmware of our own | 7.2 s to the kernel's first line, 10.9 with the trimmed stock one | The direct boot made firmware unnecessary the same day |
| Copying the VM's memory at the hand-over | To prove that no firmware is needed | It did, at 38.1 s a start, 13 of them for reading the copy. Never meant to stay |
| Our own kernel as the product | It could leave out what a VM doesn't need | About 1.5 s faster once, then Apple's own kernel got most of the same savings by changes in memory. The owner prefers Apple's |
| A smaller kernel collection made with Apple's tool | Fewer drivers | 9.8 s against 10.3, but it needs Apple's debug kit, which can't be shipped |
| Unpacking only the often used parts of the library cache | Less disk | 5.3 s against 4.5 packed and 3.3 unpacked: slower than doing nothing |
| An agent without the C library | A faster start of our program | 0.3 to 0.4 s at most, never built |
| `launchd`'s restore mode | 11.7 ms in somebody else's log | Slower here than our own process 1 |
| Docker, Podman and the Android emulator inside the VM | On the list of applications | Needs a VM in the VM; not possible on Apple silicon, months of work on Intel |

## Speed that wasn't

| Idea | Measured | Verdict |
|---|---|---|
| Fill the VM's memory from the side while it starts | 6.62 s against 6.21, six starts each | The Mac hands out first uses one at a time, so it only takes turns with the VM |
| Waiting processors use pages ahead | 3.49 against 4.18 s first, 4.72 against 3.74 later | Good for the kernel of one day, bad for the next day's |
| Fewer settings of the timer | 3.54 against 3.31 s | Slower in three of five |
| Bus settings read from memory | 1.78 against 1.77 s | 500 reads were too few to matter |
| Fewer calls into the hypervisor at each stop | 12.5 against 12.6 s | Nothing |
| Kernel protections off (page tables, `W^X`) | 2.47 against 2.54 s | Noise |
| No check of pages against their signatures | 0.10 s slower in the middle of six rounds | Nothing, and it loosens more than it says |
| A static helper that answers the first command | 1.54 against 1.23 s | Slower beside the usual start; in place of it at most 0.35 s. Parked |
| Eight threads for listing the Mac's files | 29 against 26 s with one | With 32 threads 15 s |
| 2 MB pages as one entry of the page tables | | Each try lost its Mac |
| The processor's newer interrupt controller mode with timer deadlines | | Two Macs lost at the third such start |
| Clock register bit "update in progress" | 3 of 3 starts never came up | To save 2,000 stops |

## Guesses that were wrong

| What we saw | What we believed | What it was |
|---|---|---|
| The edk2 fix hung | Apple's device needs its control handshake | A timer that our patch had left running |
| Jobs on GitHub hung | Our VMM hangs | A leftover `tail -f` in a script |
| Disk timeouts every 30 s | The address of an interrupt is kept too long; that was a real fault, but not this one | Interrupt lines counted off by one |
| The direct boot stopped | Number of processors, memory, a lock, the form of the hand-over | Apple's kernel waits for a machine ID that we didn't pass |
| 1,024 disk buffers made process 1 slow | Too few buffers | Unknown to this day; the suspicion was withdrawn, and 2,048 is fine |
| GitHub's Macs fell silent | Memory, network, `hdiutil`, our VMM, each in turn, then plain chance, 1 in 13 | They wear out by VM starts, most at the 15th to 20th, with any program |
| Programs were killed after the start | Only programs with one rare mark | All with the usual strict marks, 23 of 33 |
| Commands ended with status 129 | The new agent starts too late | The kernel shut a socket that only a message still held |
| macOS 26 as host stopped working | A change in macOS 26 | An old copy of our own script |
| A crash in the kernel's shared page | It explains our six unexplained crashes | It explains none of them |
| The layer was too small to read | Lost data | Freed space was still being given back when the step ended |
| 10.7 needs a second bank of clock memory | A patch was written | A machine ID of zeros. The patch was never needed |
| macOS 14's network was silent | The kind of interrupt | A firewall driver that waits for a service |
| Terminal stayed black for 30 s | Seven guesses, [chapter 11](chapters/11-apple-silicon.md#thirty-seconds-of-black) | Nobody told the window server to begin |
| A start "with fewer checks" crashed | Checks can't be switched off | Two labels in the wrong order; it was another variant |
| Swift programs from Linux crashed on the Mac | Two copies of a library in one program | The linker had dropped parts that Swift looks for by name (with another linker `uvm` starts on a Mac, 0.0.10) |
| A window turned black as it closed | Our own drawing; a spinner was put over it | macOS's closing animation draws it black for a tenth of a second |
| Calculator had no window | The large library cache | Its icon was too long for one message |
| Minimized windows took 5 s to come back | We answered too soon | Our answer lacked the number of the request |
| Safari's pages were empty | WebKit's drawing | The sound server ended at every start, and WebKit waited for it |
| HTTPS failed in a Linux guest, "bad MAC" | The VM loses the processor's vector registers | BusyBox's own TLS, which fails without a VM too. `openssl` was missing in the guest |
| The iOS UI test timed out | The phone is too slow | Three causes: a simulator run by root, a service we had left out, tests begun too early |
| A start "ended by itself" | The VM | Our script looked for the VMM once with `pgrep` and missed it (inferred from one log) |
| Safari must not know that it is in recovery | Every program was told so | The keeper of containers ended at once. One variable less for Safari is enough |

## Claims we had to take back

- **"Our own kernel may run and be published anywhere."** Three hours later 44 of Apple's headers with a stricter licence turned up in its source.
- **"0.2 s for sure"** for the signature in two parts: over the whole start it's 0.13 to 0.21 s, faster in 9 of 12 pairs.
- **"The first command is 1.2 s slower because of us"**: part of that was the test's own client, which started a new Python each time.
- **"As fast as Apple's kernel or faster"**: three rounds that overlap show neither.
- **"10.8.5 isn't reliable"**: right when said; one compiler setting later it did 21 of 21.

## What they have in common

1. **One start proves nothing** on machines that differ by a factor of two. The false gains nearly all came from single starts or from comparing across Macs.
2. **A dump beats a guess.** The two longest hunts, the direct boot and the 30 s of black, ended once we saw who waits and who calls.
3. **Look for your own mistake first**: old builds, leftover processes, labels in the wrong order, old scripts.
4. **A stop that looks like speed's enemy may be somebody's safety net.** The 30 s timer was one: without it the screen would have stayed black for ever.
