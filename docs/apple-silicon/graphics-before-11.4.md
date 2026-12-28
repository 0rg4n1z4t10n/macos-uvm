# Drawing with the graphics chip on macOS before 11.4 (Apple silicon): every way

28 December 2026. For Pedro's decision. All of it runs in test VMs only, and nothing here is on by default.

macOS 11.4 is the first release with a complete graphics driver for a VM on Apple silicon. This page lists every way to let 11.0.1 to 11.3.1 draw with the Mac's graphics chip: how far each got, what it changes, and which rule it breaks. Ways that failed stay in, with the reason.

How each statement is known: **[tested]** on Pedro's M5 Max; **[Linux]** built or run on Linux; **[read]** in Apple's own files, by names, sizes and which function calls which; **[guess]** none of these.

## Where it stands

| Way | 11.3, 11.3.1 | 11.1 to 11.2.3 | 11.0.1 | What it changes |
|---|---|---|---|---|
| 1. Add only the missing Metal file | **Draws with the graphics chip** [tested]; its screen needs a cure | Not enough, the kernel half is missing too | Not enough | One added driver |
| 2. All drivers of 11.4 on the release's own kernel | Joins, waits for the Mac [Linux] | 11.2.3 joins, waits for the Mac [Linux] | Joins, waits for the Mac [Linux] | Added drivers; two of Apple's shared drivers come from 11.4 |
| 3. 11.3's or 11.4's kernel under the older system | Not needed | Prepared, waits for the Mac | Prepared, waits for the Mac | The kernel is another release's |
| 4. The release's own Intel-type driver | Not needed | One base part exists for Intel only | One base part exists for Intel only | We'd write that base part |
| 5. A Metal driver of our own | Possible, very large | Possible, very large | Possible, very large | Two added drivers of ours |
| 6. An imitated iPad-type screen | No drawing with the chip | No drawing with the chip | No drawing with the chip | New hardware in our VM |
| 7. Today's helper | Works [tested] | Not tried here | Works [tested] | One program of ours |

**What I'd do:** way 2 for all of these releases, if the runs on the Mac bear it out. It keeps each release's own kernel and libraries, borrows only drivers, and is one and the same change everywhere. Way 1 is the smaller step for 11.3 and 11.3.1, but it needs a cure of ours for 11.3's own driver, which 11.4's has from Apple. Way 7 stays the one that needs no other release.

### What I had wrong in the earlier version

- "11.4's drivers don't fit 11.0.1 to 11.2.3." They do, if the two shared drivers under them come along. Nothing else in the VM uses those two. [Linux]
- "The library IOGPU may have to be replaced." It writes the list of what a drawing uses in another way, but the records in it are the same: 64 bytes, up to six pictures each, with the same fields in the same places. [read]
- "17 of the screen's calls have other numbers." I had counted the filled places of a table that has gaps. 77 calls have the same number in 11.0.1, 11.2.3 and 11.3. Only seven of the ambient light sensor are gone, and one call hands over 628 bytes instead of 612. [read]
- "Apple left the Metal file out of 11.3 by mistake." The first three betas of 11.3 have it, the fourth no longer does. So it was taken out on purpose. [read]

## What a picture needs

1. **The kernel half:** a driver that talks to the Mac's graphics through our VM (`AppleParavirtGPUIOGPUFamily.kext`), with `AppleParavirtIOSurface.kext`, on two shared parts of Apple's: IOGPUFamily and IOMobileGraphicsFamily.
2. **The Metal half:** a file that programs load to use Metal (`AppleParavirtGPUMetalIOGPUFamily.bundle`).
3. **The compiler for shaders:** `libAppleParavirtCompilerPlugin.dylib`, in the library cache of the full system.
4. **A screen that the window server accepts.** The kernel half brings one. Without it, today's helper can show the picture that the graphics chip has drawn.

| | 11.0.1 | 11.1 to 11.2.3 | 11.3, 11.3.1 | 11.4 |
|---|---|---|---|---|
| Kernel half | no | no | yes, without one call | yes |
| Metal half | no | no | no (in betas 1 to 3: yes) | yes, 463 KB |
| Compiler for shaders | yes | yes | yes | yes |
| Libraries that the Metal half asks for | all | all | all | all |
| Shared kernel classes that another shape would break | 0, if both shared parts come along | the same | 0 | |

All [read].

### Other kernels, debug kits and betas

| Where | Kernel half | Metal half |
|---|---|---|
| The system disks of 11.0.1 to 11.2.3, from which every kernel of theirs is made (M1 and developer kit) | no | no |
| The system disks of 11.3 and 11.3.1 (M1 and VMs) | yes | no |
| 33 of Apple's debug kits, from the first beta of 11.0 to 11.4 | no, nor any kernel for VMs [read on Pedro's Mac] | no |
| 11.0 beta 3 | no | no |
| 11.3 beta 1 | yes, 252 KB, with the screen in a driver of its own | **yes** |
| 11.3 beta 2, beta 3 | yes, 291 KB | **yes** |
| 11.3 beta 4 to beta 8 | yes, 291 KB | no |
| 11.4 beta 1 | yes, 295 KB | yes |

[read] Apple still serves all of these betas as whole updates. The first beta's kernel half was built against the new shared parts already, so it fits the older releases no better. [Linux]

## 1. Add only the missing Metal file: 11.3 and 11.3.1

- **Tried:** 11.4's Metal file in 11.3's system, with 11.3's own kernel, drivers and full library cache.
- **How far:** Metal offers the graphics chip, and filling, compiling, computing and drawing with blending give the right results. [tested on 11.3] The screen first stayed black.
- **Why the screen stayed black:** 11.3's driver never wakes whoever waits for the graphics chip. Each wait lasts its limit of one second. So the screen appears after the window server has looked for it. 11.4's driver has the missing call. [read, tested] With that call added in the VM's memory, the window server opens the screen. [tested]
- **Two changes to our copy of the file:** its name for the shader compiler is that of 11.4, and 11.3 has the compiler under another name. Apple's signature no longer covers that one text, which matters only with the checks on each page switched on.
- **Kind:** driver. **Rule it breaks:** pieces of one release in another.
- **Left:** a picture on the screen. Way 2 may do that without a cure of ours.

## 2. All drivers of 11.4 on the release's own kernel

- **Tried on Linux:** the kernels of 11.0.1, 11.2.3 and 11.3, each joined with four drivers of 11.4: IOGPUFamily, IOMobileGraphicsFamily, AppleParavirtIOSurface and AppleParavirtGPUIOGPUFamily. All join and are placed in memory without a missing name. [Linux] 11.3's four drivers join as well.
- **One gap:** 11.0.1's and 11.2.3's IOSurface lacks a function that only the hardware cursor asks for. Four instructions of ours answer it.
- **What it replaces:** IOGPUFamily and IOMobileGraphicsFamily, the shared bases for graphics chips and screens. In a VM only these drivers use them. IOSurface, on which 34 other drivers rest, stays the release's own.
- **What may still go wrong:** a field that means something else in the older library. [guess] The older library hands over 612 bytes for a new picture. The newer driver takes only 628, so 25 instructions of ours lengthen the older record. [Linux, in an emulated processor]
- **Speed:** the Mac's graphics chip draws, as on 11.4 and later. No figure yet.
- **Kind:** two added drivers and two in place of Apple's older ones. **Rule it breaks:** pieces of one release in another.
- **Left:** the runs on the Mac.

## 3. 11.3's or 11.4's kernel under the older system

- **Idea:** 11.3.1's kernel for VMs with all its own drivers, and only the system above it from 11.2.3 or 11.0.1. Nothing has to be joined by us.
- **How far:** prepared, not run yet.
- **Rule it breaks:** "one macOS release per VM", the plainest break of all these: the kernel is what most of a release's behavior comes from. Such a VM says little about how 11.0.1 behaves.
- **Good for:** a quick answer to whether the older libraries work with the newer drivers.

## 4. The release's own Intel-type driver

- **Find:** 11.0.1 to 11.3.1 already hold a second graphics driver for VMs, built for Apple silicon too: `AppleParavirtGPU.kext` and `AppleParavirtGPUMetal.bundle`. Intel VMs use it. [read]
- **Why it doesn't start:** both rest on an older shared part, `IOAcceleratorFamily2`, and its kernel driver is built for Intel only (971 KB) in 11.0.1, 11.2.3 and 11.3. The library that belongs to it is there for Apple silicon. [read]
- **What it would take:** that kernel part written by us for Apple silicon, from the names it has to offer and the Intel version's behavior. Months. [guess] Our VM would also have to offer the graphics card as Intel VMs see it.
- **Its charm:** every file of Apple's in the VM would be the release's own. **Rule it breaks:** none.

## 5. A Metal driver of our own

Three forms, from small to large:

- **Our kernel half under Apple's Metal half.** Apple's kernel half has about 640 functions. With way 2 working there is no reason for it.
- **Both halves ours, passing Metal's calls on to the Mac's Metal.** The system's own library MetalSerializer turns Metal's calls into a stream, in every release since 11.0.1, and Apple's Metal half is built on it. Ours would have to fill in all of Metal's device interface. Months. [guess]
- **Metal in software.** I found no complete one in macOS. The part named MTLSimImplementation, in every release, is the receiving end for iPhone simulators and passes their drawing on to a real Metal device, so it needs one below it. [read by name; its use is a guess] It could serve as a pattern.

**Rule it breaks:** none. The A12Z's own graphics chip imitated under Apple's unchanged driver would be the last form. That chip has no public description, its driver loads a program of its own into it, and it would have to run shaders in the A12Z's machine language. I'd call it out of reach. [guess]

## 6. An imitated iPad-type screen

The kernel for 11.0.1 to 11.2.3 is that of Apple's developer kit with an A12Z, the iPad Pro's chip. Its screen driver, `AppleMobileDispH11G.kext`, is in every release from 11.0.1 to 11.4 (1.2 MB). Our VM would play the hardware it expects. Nothing of Apple's changes, and no other release is involved.

What the driver expects, from the developer kit's own device list and from the driver [read]:

- **Registers:** one block of 3 MB and five small ones, for the screen's controller. 946 of the driver's 4379 functions deal with writing them, partly through a list that the hardware fetches by itself.
- **Memory translation:** a DART of the T8020 kind with two separate users, one for pictures and one for that list. We already imitate Apple's interrupt controller and PCI port for this kernel, but not yet a DART for a screen.
- **Interrupts:** nine for the controller, one for the DART, one for the plug.
- **Power and clocks:** four power switches and two clocks.
- **A second processor inside the controller.** The driver loads two programs of Apple's into it, for timing and for colors, and then talks to them through mailboxes: 285 functions. We would have to play those programs, not only the chip. There are settings to force a "normal mode" and a line that says "disabling M3". Whether a picture is possible without the second processor is open.
- **A plug:** a DisplayPort link. The driver has a stand-in for it, switched on with the start argument `iomfb_video_if_stub`, so this part can probably be left out. [guess]

What it would give: no drawing with the graphics chip, only a screen. The window server hands over finished pictures itself, with a signal for each, so no helper and no extra copy inside the VM. Drawing still happens on the processors, because no Metal driver comes with it. [read]

**Size:** the largest piece of hardware imitation in the project so far. Our PCI port and interrupt controller together are a small part of it. [guess] The largest unknown is the second processor. The registers have no public description for this chip. Asahi Linux describes the later M1's, which works in another way, with a much larger program on its second processor.

**11.3 and 11.3.1** hold the same driver but run on Apple's kernel for VMs. There it would need its device description added too. [guess] They don't need it, since they have Apple's own VM screen.

**Upkeep:** the driver changed little between 11.0.1 and 11.4 (by size), so one imitation could serve all. [guess]

## 7. Today's helper, no graphics chip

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
- **A fault that's closed:** with 2 to 6 processors, the window server of 11.0.1 and 11.3 stopped for good after 1 to 3 s of scrolling. It was Apple's own fault in how work is handed out (libdispatch), fixed by Apple in macOS 13. With the same bit changed in the VM's copy, 17 of 17 runs stay alive. [tested]
- **Apps:** no Metal. The size is fixed at 1920 by 1080 points.
- **Security checks:** unchanged. The helper can see the whole screen, as a screen recorder can.
- **Upkeep:** ours, small.

## How it would show to the user

Proposed for ways 1 to 3, and the same for any later borrowing. The names may change with the uvm tool.

- **Off by default.** Without the lines below, 11.3 starts as pure 11.3, with way 7. If a program then finds no Metal, nothing is switched on by itself.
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
             (one such entry for each borrowed driver)
  ```

  and in `uvm images` a mark behind the version: `11.3+graphics-11.4`.
- **Inside the VM,** a text file with the same list in our own folder, so that a bug report from the VM shows it. macOS's own version number stays 11.3.
- **In a pushed image:** the image's settings and an annotation hold the list: name, release, build, hash and kind. Apple's file itself is never pushed. Whoever runs the image fetches it from Apple on their own Mac, and its hash is checked. `uvm pull` and `uvm run` show the line above for such an image, and `--no-borrow` refuses it.

## In which order I'd test

| # | Question | Test | State |
|---|---|---|---|
| 1 | Does 11.4's Metal file draw on 11.3? | Metal off screen | **Yes** |
| 2 | Do 11.4's four drivers give 11.3 a screen as well? | Way 2 on 11.3, Terminal without the helper | Handed over |
| 3 | Do the older libraries work with the newer drivers? | Way 2 on 11.2.3, then 11.0.1: Metal off screen | Handed over |
| 4 | Does their window server draw to 11.4's screen? | The same VMs, Terminal without the helper | Handed over |
| 5 | If 3 fails: is it the kernel or the library? | Way 3 with 11.2.3 | Prepared |
| 6 | Same on 11.1, 11.2 to 11.2.2 and 11.3.1? | One start each | After 4 |

## Sources

Apple's restore images and whole updates, on Apple's server: drivers, library caches and the developer kit's device list (names, sizes and behavior only, compared on Linux with `compat/arm64/half11.py`, `calls11.py`, `table11.py`, `diff11.py`, `numbers11.py`, `slices11.py` and `gfx11.py`). Apple's public source of libdispatch. The debug kits were listed on Pedro's Mac. Asahi Linux's public notes on the M1's screen, read and not copied. Earlier page: [apple-silicon-windows-11.md](../apple-silicon-windows-11.md).
