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
| Kept settings for Terminal alone | 1,234 → 830 ms, the night's largest cut for one app | The owner: not for single apps. The form for any app helps only Terminal |
| Pointing out macOS's library cache as complete, and touching its pages early | 0.2 s each at first | Both cured a symptom. Once the calls out of the VM were gone, they were worth 0.02 s |
| The full system's library cache for macOS 11's graphics | 2.4 GB for two missing libraries | Two small files of 0.4 MB do it |
| A monitor around Rosetta for Intel guests | Apple's own translator | 16 to 24 µs for each stop; about 5 would have been bearable |
| Apple's hidden setting for a processor emulator | It looked like a way in | It wants a file that Apple ships nowhere |
| Installing macOS 27 with Apple's framework on the owner's Mac | The usual way to a full system | It can't run in our sandbox, and wasn't needed: our own disk has Apple's seal |
| Links over Recovery's folders, so that the full system's apps find their files | It copies nothing | Seven rounds of making paths look right. `pivot_root`, which Apple uses for this, did it at once |
| Speaking to the window server as the login window does, without a login | Only one app was wanted | Accepted, and no window came. A day later it worked, with a session made by `launchd`'s own calls |
| m1n1 as a hypervisor inside the VM | To watch the kernel from below | Apple's framework gives that level only in Arm's older form |
| Two pixels for each point where the processor draws, macOS 11 | Sharp text | 1.3 s of a processor instead of 0.3 for four seconds of scrolling. Out the same night; with the graphics card it costs nothing |
| Asking Apple's service for an old installer with a made-up Mac | The recoveries came that way | Refused nine times. It wants a sum over a real Mac's numbers, so we stopped |
| Recovery as a whole, from its own start page | One entry less to explain | It asks Apple whether the Mac is activated. That protects stolen Macs, so it stays |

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
| Disk in memory, fewer tasks, a shorter driver list, all three (0.0.29) | 3,725 to 3,774 ms against 3,755 | Nothing visible. Two of them did help once a larger swing was gone: a "nothing" only says that the gain is smaller than the noise |
| A screen of 120, 240 or 480 pictures a second | 707 to 724 ms against 710 | Nothing |
| WebKit's kept rules, in a folder that macOS trusts | 712 against 708 ms | Nothing |
| A kept list of keyboards | 1,056 against 1,050 ms | Nothing, though it saves 25 ms of work |
| Without macOS's old logging service, 127 ms of work | 741 against 745 ms | Nobody waits for it |
| Reading ahead only the pages that were used | 13 to 24 ms slower | Some pages count as unused and are needed |
| Start disk in memory; no window made ahead; plain threads | 40 ms in Disk Utility only; nothing; nothing | One stays as a choice |
| Fixed addresses in Apple's Intel kernel | 12.6 ms with and without | The changed functions are never called. A setting for debuggers does it |
| Kept translations handed on between ended processes | Nothing in a test like a build | Sharing them by page did it: 6.6 → 3.8 s |
| A library cache for Intel 10.15's recovery | 10.0 s against 7.8 | Nobody used it: the files on the disk go first |
| Waking the window server early in a full start | Nothing on top | It was woken in time already |
| 85 services less in all of Intel 10.15.7 | 5.3 to 5.5 s against 6.1 to 7.6 | Quicker, but macOS complains about a missing account, so it isn't the rule |
| Jumps that remember their first target | Nothing | The owner: no engine that guesses. Out the same day |
| Services started ahead for a single app | Calculator 2.54 against 2.68 s, Notes nothing | Behind a switch. A second hold-up hid the gain at first |
| Asking for the user's session earlier | Worse: a no lasts for ever | `launchd` has nothing to give before 0.97 s |
| A home folder in which each app was open before | 0.15 s in Notes only | Nothing |
| m1n1 as a quicker way to start | 0.05 s slower | Never meant as one |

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
| Terminal opens in about 3 s | That is what the user waits | 3.8 to 28.9 s from the click. We had counted neither our own work before the start nor the picture |
| Twelve versions answered 60 of 60 times | They work | In 12 to 15 nothing in `/dev` worked; `echo` doesn't need it |
| A task of `launchd` always takes 0.21 s | It waits for the disk | Work: two calls out of the VM for each pointer. A wait would vary |
| Menus can't be see-through with the card in our process | Only Apple's own process may do that | A flag promised the VM more memory than it gets |
| Web drawings in 3D stay empty | The graphics card | Recovery has no library for them |
| Apps in a sandbox need two seconds more | macOS is slow there | A pause of our own |
| Safari crashed for want of a symbol | Two disks appear in the wrong order | The Mac's own symbols, put there by us, were in the way. It opened when they were hidden |
| macOS 11 has no kernel for a VM | 33 builds searched, in their boot files | 11.3 has one, on the disk inside the image |
| 11.4's graphics drivers don't fit 11.0.1 to 11.2.3 | Other call numbers, other shared parts | We had counted a table with gaps; and two shared drivers can come along |
| Our copying helper is faster than a graphics card | A card has to be set up | The test threw away the compiled programs before each start |
| 11.3 freezes when text scrolls | Our helper | One bit in Apple's `libdispatch`, which Apple cured in 13 |
| A missing interrupt keeps 11.3's screen black | The card's driver | It was raised each time; the driver never woke who waited, and an idle picture covered the rest |
| Apple silicon Macs lack the two keys | Our VMM had asked | It had asked from inside a sandbox that forbids it. The M5 really lacks them, but that took four more tries to know |
| Intel 10.15's first window needs 125 s | The translation | 90 s of it are Apple waiting for a Bluetooth keyboard |
| `lca_has_keyboard` ends that wait | The program's text names it | It is read after the wait |
| The icon program crashes in all of macOS 27 | Our graphics card writes into its memory | A file damaged by our own power cuts, copied with every disk (inferred) |
| macOS 14 and 15 show a grey desktop | Our graphics can't show films | The picture was taken during the shutdown |
| The kernel wants a ticket for the system volume | It says "authenticate" | It wants Apple's record of the hash, 208 bytes, as a Mac's firmware hands it over |
| 12.6.1 can't find a volume | It isn't there | It is hidden from programs until all drivers have settled |
| The test folder has room left | `du` said so | The app counted 35 GB more. Neither counted what the disk really gave |
| Full macOS from 13 on needs 2 s to its first command | The system isn't up yet | It was, after 0.6 s. Our agent stood in a queue |
| The first of two waits gone, nothing quicker | The wait didn't matter | A second one had stood in its shadow |
| 27.3.1's icon service crashes | Our power cuts had damaged a file | The graphics card wrote back whole pages, over a neighbour's memory |
| No copy at all is the cure for that | All tests passed | The kernel panicked under real apps ten minutes later |
| Noise in a side bar | Our newest change to the card's memory | It was there without it. A picture on a buffer that had moved |
| Rosetta calculates rightly but for one flag | 400,000 additions tested | The test asked the flag whether the flag was right |
| The single app has grey buttons | A service is missing | One too many, which takes the front |
| macOS 14.0 stops with 13.6's old message | 13.6's cure is wrong | It needed 13.6's second cure as well |
| macOS's sealing tool fails over a file | Our disk stores files with holes wrongly | The file was our own, written into the volume by a relative path |
| An unknown instruction in 10.14.6's Safari | The last change, a keychain | The instruction lay across two pages, and the second wasn't in memory |
| A page of a program is damaged on the disk | Apple's installer, or our copy | Our engine put a store across two pages in one place. The disk was fine |
| 10.12.6's Recovery reads the disk too slowly | macOS slows down background programs | The kernel slept half a second for each question about a folder |
| Library cache of 10.12.6: Security is missing | The tool doesn't find it | 43 stand-ins with one identity, thrown out together |
| Kept translations are used | The option printed "2 places" | It had changed two places that nobody calls, and the file was refused at each start by a check of ours |
| Eight processors are busy from 0.6 s on | Hard work | Partly our own idle loop, which had moved |

## Claims we had to take back

- **"Our own kernel may run and be published anywhere."** Three hours later 44 of Apple's headers with a stricter licence turned up in its source.
- **"0.2 s for sure"** for the signature in two parts: over the whole start it's 0.13 to 0.21 s, faster in 9 of 12 pairs.
- **"The first command is 1.2 s slower because of us"**: part of that was the test's own client, which started a new Python each time.
- **"As fast as Apple's kernel or faster"**: three rounds that overlap show neither.
- **"10.8.5 isn't reliable"**: right when said; one compiler setting later it did 21 of 21.
- **"Terminal opens in about 3 seconds"**, and every app figure before 0.0.28: counted from the VM's start.
- **7.9 s for a first window on 11.3, and a first window on 11.0.1**: the windows were black. A rule of our clock counted any picture after five seconds.
- **"0.5 s faster without a graphics card"**: 0.05 s, and slower at work.
- **"Our graphics can't show video"**, said for some hours, about 15.6.1.
- **"11.4 is the first macOS with a graphics driver for VMs"** holds for complete ones only: 11.3 lacks a single file, which its first three betas still have.
- **"All tests passed, it's done"**, about the graphics memory: ten minutes.
- **"Rosetta calculates rightly in our VM"**: not for NaN, until 29 December, 17:37.
- **"Apple silicon only: 11.4's drivers stay in test VMs"**: the owner decided otherwise on 30 December.

## What they have in common

1. **One start proves nothing** on machines that differ by a factor of two. The false gains nearly all came from single starts or from comparing across Macs.
2. **A dump beats a guess.** The two longest hunts, the direct boot and the 30 s of black, ended once we saw who waits and who calls.
3. **Look for your own mistake first**: old builds, leftover processes, labels in the wrong order, old scripts.
4. **A stop that looks like speed's enemy may be somebody's safety net.** The 30 s timer was one: without it the screen would have stayed black for ever.
5. **Ask of each figure what the test did before the start**, not only what it did after it. Three of the wrong results above came from a folder that the test had emptied or a clock that began too late.
6. **A "no" needs a "yes" beside it.** A search that finds nothing, a question that gets refused, a check that finds two things the same: each fooled us once, and each was settled by a case with a known answer.
7. **How much a program works says little about what it costs.** Only what the person's app waits for counts.
8. **A single start by a patient script isn't a user.** Kept rules, the black windows and the crash of Safari all passed our tests and failed under the owner's hand.
9. **A test needs a judge who doesn't sit in the dock**, and somebody else's test asks what one hasn't thought of.
10. **A count of "impossible" events in every run pays.** Two faults of our engine had stood there, small, for days.
11. **A fault that "heals by itself" isn't small**, it's only not yet expensive.
12. **A shortcut has to refuse whatever it wasn't made for.** Two of the engine's three faults came from the same one.
13. **Ask how Apple does it** before making the seventh workaround.
