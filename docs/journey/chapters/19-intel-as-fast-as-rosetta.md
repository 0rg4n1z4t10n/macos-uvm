# 19. Intel macOS, whole and as fast as Rosetta

28 December 20:00 to 30 December 02:10 UTC, on the owner's M5 Max. It goes on from [chapter 17](17-intel-on-apple-silicon.md). Figures are *reports*. Notes: [other-processor-05 to 15](../notes/other-processor-05-a-whole-intel-macos.md), [2026-12-29](../notes/2026-12-29-code-that-fits-any-address.md), [apple-silicon-83](../notes/apple-silicon-83-mountain-lion.md).

## A whole system in 108 seconds

Until then only recoveries ran. A whole Intel macOS is 489,250 files in a package of 7.5 GB. Apple's installer wants a Mac that it knows. What it does with the system itself is small, so the recovery in the VM did just that, with Apple's own tools: unpack one package, copy a template, make two caches. We had guessed 10 to 25 minutes.

All of 10.15.7 showed its desktop at the first try, forty seconds after the start; the second start had it within ten.

![All of Intel macOS 10.15.7 on the M5 Max, with Terminal](../pictures/28-intel-catalina-desktop.jpg)

*All of Intel macOS 10.15.7 on the M5 Max, with Terminal*

**10.8.5 and 10.7.5 came by their own installers**, in 434 and 220 s. Mountain Lion's said no five times, each time for a reason of 2013: a driver for Macs with two graphics cards, an EFI partition that nobody reads, a font service whose program Apple keeps scrambled, a disk image under a name that only a desktop gives it. The fifth was ours, a script that worked out a file's name before it had its two parts.

![OS X 10.8.5 on the M5 Max](../pictures/29-intel-mountain-lion.jpg)

*OS X 10.8.5 on the M5 Max*

**Lion's clock.** It ran ten times slow. The first cure gave the VM exactly a thousand million ticks a second, and Lion stopped dead after 46 ms: its kernel works out a factor that doesn't fit into 32 bits at exactly 1 GHz, so it became 0 and no time ever passed. The clock ticks twice for each nanosecond now. Snow Leopard's kernel, from Apple's update to 10.6.8, runs too; a whole 10.6 waits for a disc.

## The target: 125 ms

On 29 December the owner set it: each job within 125 ms of Rosetta. The yardstick is a build of 24 C files with Apple's compiler.

| Seconds, middle of the VM's later starts | One file at a time | Four at a time |
|---|---|---|
| Rosetta | 2.52 to 2.58 | 0.71 to 0.72 |
| Our VM, 28 December, fixed addresses | 5.5 | 3.8 |
| 29 December, 05:45, macOS's own random addresses | 11.5 | 8.8 |
| Translations that fit any address | 6.9 | 4.3 |
| 10:23, one translation for each program and library | **2.58 to 2.59** | **0.77 to 0.78** |

So it was met that morning, with the settings that a user keeps. What did it:

- **Code that fits any address.** macOS puts a program at a new address each time it starts. The engine wrote addresses into its translations, so a compiler that runs 24 times was 24 programs. The places that depend on the address are few. They are listed now and filled in. A switch translates each piece anyway and compares: 6.4 million without a difference.
- **A home for each library.** Copying still cost 3 s of 5.6. So each program and library has an address that nobody uses, and its code adds the distance from there. At first that gained nothing: 14,000 pages found at home, 605,000 not. There was room for four distances, and a system without a library cache has forty.
- **Fewer words, not better ones.** We had looked for slow instructions. The processor waited for its instruction cache. The same 2 MB of Intel code took 1.57 million ARM words and takes 0.62 million.

**The crash that came with it.** With random addresses, three of nine VMs died. A program stopped by a page fault went on in translated code that had been thrown away meanwhile. No test had filled the list that is emptied then. The new one makes that list so short that it is emptied all the time.

**Against native code** the VM is 1.4 s behind in that build, and Rosetta nearly as much. One idea, jumps that remember where they went last, gained nothing, and the owner asked not to go toward an engine that guesses.

## Waiting, again

Most of what made the old recoveries slow was no work at all. Seconds from the VM's start to a shell in Terminal, later starts:

| | An early figure | Now |
|---|---|---|
| 10.15.7 | 7.0 | 1.9 to 2.0 |
| 10.14.6 | | 3.3 to 3.4 |
| 10.13.6 | 12.2 | 2.5 to 2.7 |
| 10.12.6 | about 20 | 3.0 and 3.4 |
| 10.11.6 | 35 | 2.9 and 3.3 |
| 10.10.5 | 11 to 12 | 1.9 and 2.4 |
| 10.9.5 | | 1.8 and 2.0 |
| 10.8.5 | | 1.4 and 1.6 |
| 10.7.5 | 7.4 | 2.5 and 2.7 |

- **Half a minute for Bluetooth**, once more: the window server of 10.9 to 10.12 waits until every driver has settled.
- **Half a second for each folder.** For anybody but root the kernel asks a service which groups a user is in. A recovery starts its windows before that service, and the kernel sleeps half a second for each question. Apple's public source has the line; it is left out in all nine kernels.
- **Three seconds of grey.** The window server shows nothing until it is told to begin, as on [Apple silicon](11-apple-silicon.md#thirty-seconds-of-black). One call, there since 10.7.
- **The font list**, made anew at each start because nothing lasts in a recovery. All releases look first for one that came with the system, so Apple's service makes it once.
- **Two seconds for a sound device** that Terminal asks for its bell.

**How a system knows that it is a recovery.** Terminal of 10.14.6 ended itself, that of 10.13.6 never showed. Both ask one thing: can the start disk be written? Ours could, since we had thrown out Apple's 25 small memory disks to save two seconds. One disk does the work of the 25 now.

## All of 10.15.7, start to Terminal

7.6 to 8.2 s at first, 6.1 to 7.6 with four processors and 5.2 to 6.0 with eight at the end of the 29th. Nothing stood out any more, so a thousand notes a second were cut into stretches of 50 to 500 ms, and each was asked who works. That found a search for probes nobody uses, the password's 67,567 rounds of arithmetic, done twice, and one lock of ours.

## Three faults of our own engine

| What was seen | What it was |
|---|---|
| 10.13.6 panicked in one start of two | A shortcut left out stores of zeros over zeros. They were how the monitor learnt that a page was no table any more. 24 starts since without it |
| Safari of 10.14.6 passed for the owner and crashed in the lab, two hours later | An instruction across two pages, the second not in memory. The decoder called it unknown before it saw that it was cut |
| macOS refused a page of Terminal, then of another program | The same shortcut again: a store across two pages landed whole on the second. 86 of 4,000 wrong in a test kernel made for the suspicion, none after the cure |

The last was found at two in the morning on the 30th. **It is in Boot Tests 0.0.62 to 0.0.65**, so an Intel failure from those that comes and goes proves nothing. The cure is in 0.0.66; at the time of writing it had run on Linux only.

## Every release that Apple still has

The owner wants each one from 10.7 on, from Apple's own servers. There are 209 builds of 61 versions from 10.7 to 10.15.

- **Recoveries of 89 builds**, 69 of them out of Apple's updates. Only the pieces with the recovery are fetched, 4 to 7 s each on GitHub's Linux machines.
- **Whole systems:** Apple has 18. Its updates say of themselves that they can make 82 more from those. That is by reading: the first one tried, on 10.15.7, left the old build in place.
- 10.14's and 10.15's updates want Apple's newer file system. Since 30 December Apple's own installer makes 10.15.7 that way in the VM, in under 8 minutes, and it starts from there.
- A recovery can ask Apple for its installer, with a sum over numbers that are built into a real Mac. We have none to send and stopped there. A small program lets an Intel Mac ask for itself; its numbers go to Apple and nowhere else.

## A question on the screen

The first automatic run over nine Intel recoveries opened 108 apps, and four failed, all Safari, in 10.10.5 to 10.13.6 ([chapter 22](22-tests-without-anyone.md)). In front of it stood "A keychain cannot be found". Letting the test press Cancel would have made the line green. Apple's published source says that a program in a recovery looks for the *system's* keychain, and nobody makes that one before 10.14. Now our start does, by Apple's own command. By this reading Apple's own recovery asks the same question; nobody has looked.
