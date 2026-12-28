# Graphics on macOS 11.0.1 to 11.3.1 (Apple silicon): the options

28 December 2026. For Pedro's decision. No VM with mixed pieces has been built.

macOS 11.4 is the first release with a complete graphics driver for a VM on Apple silicon. This page says what each older release lacks, the four ways to give it a picture, and what each way changes.

How each statement is known: **[read]** in Apple's own files, by names, sizes and which function calls which; **[tested]** on Pedro's M5 Max; **[guess]** neither.

## Summary

| macOS | Has already | A. Pieces of 11.4 | B. Imitated iPad-type screen | C. Today's helper | D. A driver of our own | My recommendation |
|---|---|---|---|---|---|---|
| **11.3, 11.3.1** | Apple's own VM graphics driver, kernel half, screen included | **Likely.** One added file, a driver | Not needed | Works | Not needed | First try 11.3's own driver alone (no exception needed). Then allow A for these two |
| **11.1, 11.2, 11.2.1, 11.2.2, 11.2.3** | Neither half | **Unlikely as it stands.** Three added drivers and at least two replaced parts of Apple's | Possible, large | Works on 11.0.1 and 11.3; not tried here | Possible, medium for the screen alone | Keep C; D (screen only) if the helper proves to be the problem |
| **11.0.1** | Neither half | As above | Possible, large | Works | As above | Keep C; D (screen only) if the helper proves to be the problem |

**The decision that's needed now is small:** may 11.3 and 11.3.1 use one driver file of 11.4, `AppleParavirtGPUMetalIOGPUFamily.bundle`? Everything else can wait or needs no exception.

Two things that I had said before were wrong, and better than I thought:

- 11.3 does not need a library from 11.4. `MetalSerializer` is in every release back to 11.0.1. [read]
- 11.3's kernel half brings the screen with it, of the kind that the window server looks for. So 11.3 may not need the helper even without any piece of 11.4. [read; not tested]

### Which versions this covers

11.0.1 (20B29), 11.1 (20C69), 11.2 (20D64), 11.2.1 (20D74), 11.2.2 (20D80), 11.2.3 (20D91), 11.3 (20E232), 11.3.1 (20E241). All eight were compared with 11.4 (20F71). 11.0 (20A2411) is out: it only came installed on the first Macs with an M1, and Apple offers no image of it.

## What a picture needs

1. **The kernel half:** a driver that talks to the Mac's graphics through our VM (`AppleParavirtGPUIOGPUFamily.kext`), built on three of Apple's shared kernel parts: IOGPUFamily, IOSurface and IOMobileGraphicsFamily.
2. **The Metal half:** a file that programs load to use Metal (`AppleParavirtGPUMetalIOGPUFamily.bundle`), built on libraries of the system.
3. **A screen that the window server accepts.** On Apple silicon it accepts only one kind, `IOMobileFramebuffer`, that of iPhones, iPads and Apple silicon Macs. [read, and seen on the Mac] The kernel half brings one (`AppleParavirtDisplay`), in 11.3 and in 11.4. [read]

| | 11.0.1 | 11.1 to 11.2.3 | 11.3, 11.3.1 | 11.4 |
|---|---|---|---|---|
| Kernel half | no | no | yes, 291 KB | yes, 295 KB |
| Metal half | no | no | **no** | yes, 463 KB (217 KB of it for Apple silicon) |
| Libraries that the Metal half asks for | all | all | all | all |
| Names that the Metal half asks for and doesn't find | 0 | 0 | 0 | |
| Calls into IOGPUFamily and their sizes, against 11.4 | the same 40 | the same 40 | the same 40 | |
| Calls into IOMobileGraphicsFamily, against 11.4 | 79, not 77; the last 17 have other numbers | as 11.0.1 | the same 77 | |
| Shared kernel classes of another size or shape than in 11.4 | 12 | 9 | **0** | |

All [read]. 11.3's own kernel half even names the missing file as its Metal half. It looks as if Apple left it out of 11.3 by mistake. [guess]

Without a Metal driver the window server draws with the processors: SkyLight has a second way of putting windows together for that case, and it's the one that draws today's pictures on 11.0.1 and 11.3. [read, tested] Core Animation's own drawing gives up when there is no Metal device. [read] So B, C and D's small form all mean drawing with the processors, as Pedro was told.

## A. Pieces of 11.4

### 11.3 and 11.3.1

| Change | Kind | What it means |
|---|---|---|
| Add `AppleParavirtGPUMetalIOGPUFamily.bundle` of 11.4 (463 KB) | **driver** | The window server and every program that uses Metal load it. Apple signed it. Its hash goes into the VM's list of trusted programs |

That's the only borrowed piece. The library cache of 11.3's full system is needed too, because recovery's smaller cache lacks MetalSerializer, but that is 11.3's own. This is how 11.7.11 works today, with 11.7.11's own bundle. [tested there; that 11.3's recovery lacks it too is a guess]

- **Will it work?** Likely. The names, the calls with their sizes, the shared classes and the libraries Metal and MetalSerializer match by name. [read] Not covered by that: a field that changed its meaning without changing its size. The function that makes compute programs differs between 11.3's and 11.4's kernel halves, so that is the first place to look. [read; whether it matters is a guess]
- **If it doesn't:** 11.4's kernel half could come along as a second driver. All 751 names that it asks for are in 11.3. [read]
- **Speed:** the Mac's graphics chip draws, as on 11.4 and later. No figure for 11.3 yet.
- **Apps:** those that insist on Metal could work. Safari and Terminal already open without it. [tested]
- **Apple's security checks:** none is switched off for this. One more hash is trusted, for a file that carries Apple's own signature.
- **Upkeep:** none expected, since neither release changes any more.

### 11.0.1 to 11.2.3

| Change | Kind | What it means |
|---|---|---|
| Add 11.4's Metal half (463 KB) | **driver** | As above |
| Add 11.4's kernel half (295 KB) | **driver** | Doesn't fit by itself, see below |
| Add `AppleParavirtIOSurface.kext` (138 KB) | **driver** | The kernel half needs it. All 363 names that it asks for are there [read for 11.0.1, 11.1 and 11.2] |
| Replace IOGPUFamily (929 KB) | **more complex** | See 1 |
| Replace IOMobileGraphicsFamily (501 KB) | **more complex** | See 2 |
| Replace IOSurface (592 KB) | **more complex** | See 3, may not be needed |
| Make the screen's calls match again | **more complex** | See 4 |
| Replace the system library IOGPU | **more complex** | See 5, may not be needed |

**Why the kernel half doesn't fit by itself.** It asks for nine names. Four come with `AppleParavirtIOSurface.kext`. The other five are missing: four in IOGPUFamily, one in IOSurface. Worse than missing names: its classes extend Apple's shared ones, and those have another size and another number of functions in the older releases. A driver built for one shape writes to the wrong places in the other, and the kernel stops. [the shapes are read; the result is a guess, but a safe one]

The more complex changes, one by one:

1. **IOGPUFamily.** The base of all graphics drivers on Apple silicon. In a VM only ours uses it, so replacing it hurts nobody else. The kernels hold all names that 11.4's asks for, and it offers programs the same 40 calls. [read] Risk: medium.
2. **IOMobileGraphicsFamily.** The base of all screens of this kind. Also used only by screens that a VM doesn't have. But 11.4 dropped two calls in the middle of its list, so 17 later calls have other numbers than the older system's library uses. Without number 4 below, the window server would call the wrong function. [read] Risk: high.
3. **IOSurface.** The shared pictures that windows are made of. 34 other drivers of the release are built on it. The older calls keep their numbers, one is added at the end. [read] With 11.3's kernel half in place of 11.4's, the name missing in IOSurface isn't asked for, and this replacement may not be needed. [read; "may" is a guess] Risk: medium to high, because so much rests on it.
4. **The screen's calls.** Either 11.4's list is put into the old order in the VM's memory, a change of ours to Apple's code, or the library IOMobileFramebuffer is replaced. That library exists only inside the shared cache, and changing the cache touches every program. Risk: high.
5. **The library IOGPU.** It also exists only inside the shared cache. The functions that list what a drawing uses were renamed and reworked between 11.2.3 and 11.3. [read] If the kernel reads that list, the old library and the new kernel part misunderstand each other, and the library must come along too. [guess]

At the end of that road, 11.0.1's kernel would run with 11.4's graphics system, and part of the shared cache would be 11.4's too. That tells little about how 11.0.1 itself behaves, which is what such a VM is for. **I don't recommend it.**

## B. An imitated iPad-type screen

The kernel for 11.0.1 to 11.2.3 is that of Apple's developer kit with an A12Z, the iPad Pro's chip. Its screen driver, `AppleMobileDispH11G.kext`, is in every release from 11.0.1 to 11.4 (1.2 MB). Our VM would play the hardware it expects. Nothing of Apple's changes, and no other release is involved.

What the driver expects, from the developer kit's own device list and from the driver [read]:

- **Registers:** one block of 3 MB and five small ones, for the screen's controller. 946 of the driver's 4379 functions deal with writing them, partly through a list that the hardware fetches by itself.
- **Memory translation:** a DART of the T8020 kind with two separate users, one for pictures and one for that list. We already imitate Apple's interrupt controller and PCI port for this kernel, but not yet a DART for a screen.
- **Interrupts:** nine for the controller, one for the DART, one for the plug.
- **Power and clocks:** four power switches and two clocks.
- **A second processor inside the controller.** The driver loads two programs of Apple's into it, for timing and for colors, and then talks to them through mailboxes: 285 functions. We would have to play those programs, not only the chip. There are settings to force a "normal mode" and a line that says "disabling M3". Whether a picture is possible without the second processor is open.
- **A plug:** a DisplayPort link. The driver has a stand-in for it, switched on with the start argument `iomfb_video_if_stub`, so this part can probably be left out. [guess]

What it would give: the window server hands over finished pictures itself, with a signal for each, so no helper and no extra copy inside the VM. Drawing still happens on the processors, because no Metal driver comes with it. [read]

**Size:** the largest piece of hardware imitation in the project so far. Our PCI port and interrupt controller together are a small part of it. [guess] The largest unknown is the second processor. The registers have no public description for this chip. Asahi Linux describes the later M1's, which works in another way, with a much larger program on its second processor.

**11.3 and 11.3.1** hold the same driver but run on Apple's kernel for VMs. There it would need its device description added too. [guess] They don't need it, since they have Apple's own VM screen.

**Upkeep:** the driver changed little between 11.0.1 and 11.4 (by size), so one imitation could serve all. [guess]

## C. Today's helper

A program of ours in the VM asks the window server for its picture and copies it to a plain screen (Apple's `AppleVirtualGraphics.kext` and a simple device of ours). Terminal opens 1.3 s after the click on 11.3 and 2.3 s on 11.0.1, Safari 1.9 s on 11.3. [tested]

- **Changes:** Apple's own driver from the same release is added. Two notes that the kernel writes about its text screen are left out, because they stop it once the screen is opened. One program of ours runs in the VM.
- **Speed:** drawing with the processors, plus the copy. Measured on 11.3, one session per case [tested]:

  | From macOS's report of a change to the finished copy | ms |
  |---|---|
  | Typing | 1.4 to 3.2 |
  | Scrolling a normal window | 2.0 to 2.1 |
  | Scrolling a 230 x 70 window (1.64 million pixels) | 8.9 to 9.6, of which 7.2 to 7.6 is asking macOS for the picture and 1.2 our copy |

  Typing is done 13 ms before the moment at which macOS itself means to show it, the large scroll at worst 3.6 ms after it. The normal window shows 24 to 26 pictures a second, the large one 22. Not compared with a newer macOS yet.
  In about 5 s of large scrolling the window server used 2.44 s of processor time, Terminal 0.21 s and the helper 0.17 s. Making the extra picture is part of the window server's share: at 22 pictures a second and 7.4 ms each, up to about 0.8 s. [calculated, an upper limit] The rest is the drawing itself, which only a Metal driver takes away.
- **Open fault:** with 2 to 6 processors, 11.3's window server stops for good after 1 to 3 s of scrolling, and so does 11.0.1's with 2 and 4. With 8 it hasn't in the few runs so far. [tested] The cause is unknown.
- **Apps:** no Metal. The size is fixed at 1920 by 1080 points.
- **Security checks:** unchanged. The helper can see the whole screen, as a screen recorder can.
- **Upkeep:** ours, small.

## D. A graphics driver of our own

**D1. The screen alone.** A kernel driver of ours that offers the window server the kind of screen it wants, and passes each finished picture to our VM. Apple's own does this in 11.3 with about 30 functions, which shows what is needed. [read]

- **Changes:** one added driver, ours. Nothing of Apple's is changed or borrowed. Kind: **driver**.
- **Speed:** as B: drawing with the processors. It saves the helper and the extra picture, up to about a third of the processor time in the large scroll and up to 9 ms for each picture. [calculated from C's figures] The larger part, the drawing, stays.
- **Security checks:** unchanged. We join the kernel's drivers ourselves already, so no other switch is needed. [tested, with Apple's drivers]
- **Upkeep:** the shared class has three shapes: 11.0.1 (436 functions), 11.1 to 11.2.3 (437), 11.3 and later (434). [read] So two builds for the releases that need it. Neither will change again.
- **Unknown:** how much more than those functions the window server insists on. Apple's class for this is private, so we write our own description of it from the names.

**D2. Metal too.** Both halves ours, or our kernel half under 11.4's Metal half. Apple's kernel half has 630 to 650 functions. Months of work, and I see no reason for it for releases of this age. [guess]

## How it would show to the user

Proposed for A, and the same for any later borrowing. The names may change with the uvm tool.

- **Off by default.** Without the lines below, 11.3 starts as pure 11.3, with C. If a program then finds no Metal, nothing is switched on by itself.
- **On in the manifest,** spelled out per piece and release:

  ```yaml
  from: recovery:11.3
  borrow:
    graphics: "11.4"
  ```

  or for one VM: `uvm run --borrow graphics=11.4 …`. Any pair that isn't on our tested list is refused, with the list.
- **One line at each build and start:** `Note: this macOS 11.3 uses the graphics driver of macOS 11.4, as uvm.yaml asks.`
- **In `uvm inspect`,** each piece with its origin:

  ```
  macOS:     11.3 (20E232), not pure
  Borrowed:  AppleParavirtGPUMetalIOGPUFamily.bundle
             from macOS 11.4 (20F71), driver, sha256 …
             reason: 11.3 has no Metal driver for a VM
  ```

  and in `uvm images` a mark behind the version: `11.3+graphics-11.4`.
- **Inside the VM,** a text file with the same list in our own folder, so that a bug report from the VM shows it. macOS's own version number stays 11.3.
- **In a pushed image:** the image's settings and an annotation hold the list: name, release, build, hash and kind. Apple's file itself is never pushed. Whoever runs the image fetches it from Apple on their own Mac, and its hash is checked. `uvm pull` and `uvm run` show the line above for such an image, and `--no-borrow` refuses it.

## Open points and the smallest test for each

| # | Question | Smallest test | Needs an exception? |
|---|---|---|---|
| 1 | Does 11.3's own kernel half give the window server a screen, without any Metal half? | 11.3 with today's graphics device in place of the plain screen, no helper. One start, a picture of Terminal | **No**, all from 11.3 |
| 2 | Does 11.4's Metal half work on 11.3? | As 1, plus the one file and 11.3's own full library cache. First our small program that asks Metal for its device, then Terminal | **Yes, one file** |
| 3 | Same on 11.3.1? | One start with 2's settings | Same as 2 |
| 4 | How far does D1 go on 11.0.1? | A driver that only announces the screen and logs what the window server calls | No |
| 5 | Can the A12Z's screen driver work without its second processor? | On Linux: read its "normal mode" to the end | No |
| 6 | Would 11.0.1's library IOGPU understand 11.4's kernel part? | On Linux: compare how both sides read the list of resources | No |
| 7 | Does the window server stop while scrolling because of the helper? | The same scrolling on 11.3 with 2 processors and no helper running | No |

## Recommendation

1. **11.3, 11.3.1:** run test 1 now. It needs no exception and may already remove the helper there. Then allow test 2, and if it passes, offer the borrowed file as described above, off by default.
2. **11.0.1 to 11.2.3:** borrow nothing, and keep the helper. **Changed after the measurement:** I no longer plan D1 as the next step. The helper keeps up with typing and normal scrolling, and D1 wouldn't make the drawing itself faster. First comes the fault that stops the window server while scrolling. D1 is worth building if test 7 shows that the helper causes it, or if large windows matter on these releases.
3. **B** stays on the shelf. It saves no more than D1 and is far more work.

## Sources

Apple's restore images of the nine builds, on Apple's server: drivers, library caches and the developer kit's device list (names and sizes only, compared on Linux with `compat/arm64/half11.py`, `calls11.py` and `table11.py`). The tests on the Mac are in `docs/apple-silicon/measured.md` and `decisions.md` of the boot test's branch. Asahi Linux's public notes on the M1's screen, read and not copied. Earlier page: [apple-silicon-windows-11.md](../apple-silicon-windows-11.md).
