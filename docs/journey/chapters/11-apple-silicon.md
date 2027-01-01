# 11. Apple silicon: 0.14 s, and windows

24 December 01:30 to 25 December 21:33 UTC, and what became of it by 28 December. The notes that the Apple silicon stream wrote itself, with more detail, are in [notes/](../notes/).

Times of *windows* on this page begin with the VM's start and end inside the VM. From 26 December on they count from the click ([chapter 15](15-app-start.md)).

## Apple's kernel without Apple's firmware

On Apple silicon Virtualization.framework runs macOS well, but always through a boot ROM and two boot stages. We wanted what we had on Intel: put the kernel in memory and jump to it.

**The working condition was odd.** GitHub's Apple silicon Macs refuse the hypervisor. So the kernel first ran there in software emulation, where times mean nothing, and only finished test apps went to the owner's M5 Max.

**What the kernel missed**, each found at the next stop: the machine's identity and a random number for the signature checker, a seed, an empty settings store, the list of trusted programs below the kernel, an encryption device for the key store, and answers to a call to the monitor for pointer-authentication keys, which the kernel makes from 19 places. Apple's public framework refuses that call, so each place is changed in memory to make one that we may answer.

- 24 December 07:09: **launchd runs**, under emulation (run 51527671518).
- 21:47: **first command on the real Mac after 0.136 to 0.146 s**, 30 of 30 starts (boot test 0.0.6; a small disk in memory, no network).
- 25 December 04:05: **with the real base, disk, layers and network 0.141 to 0.150 s**, a web page after 0.6 s, 45 of 45 (0.0.7).

**The 100 ms that came and went.** Quiet starts fell into two groups, 100 ms apart. A profile showed the first processor waiting for 59 % of a slow start. The driver that checks signatures writes about ten settings and looks only every 10 ms whether each is done. Filling them in beforehand didn't help; setting the wait to 0 did.

**Protections on.** The start with all of them on failed three times: the kernel asks the monitor for a default key, and we answered 0, which to XNU means "don't sign". Emulation had hidden it, as all processes share one set of keys there.

## Windows of the Mac, programs of the VM

The owner's goal: start an app in the VM and see it as a window of its own on the Mac. Terminal first.

### Everything black

On 25 December at 14:56 the first windows opened on the owner's Mac, and every pixel was black. A typed command ran all the same.

![Disk Utility on the Mac, all black (test 0.0.10)](../pictures/04-window-all-black.png)

*Disk Utility on the Mac, all black (test 0.0.10)*

The host's graphics framework says why only when a certain variable is set: "Task size too large", then "Invalid task" for everything after it. The virtual graphics card has levels. In our process the newest level, 0, fails, and so do 3 and 4; 1 and 2 draw. On the real Mac level 2 then ended our process, level 1 didn't. Proof: a program in the VM fills a window with red and reads back 60,000 of 60,000 red points. That ran on GitHub's Mac, whose graphics framework works though its hypervisor doesn't.

At 18:16 Terminal was seen for the first time, and took typing.

![Terminal in the VM's own picture, before the Mac showed it (test 0.0.10)](../pictures/05-first-drawing-seen-inside-the-guest.jpg)

*Terminal in the VM's own picture, before the Mac showed it (test 0.0.10)*

![Terminal of the VM in a window of the Mac (test 0.0.11)](../pictures/06-terminal-first-seen-on-the-mac.png)

*Terminal of the VM in a window of the Mac (test 0.0.11)*

### See-through title bars, and tabs that ended Terminal

![A title bar without a background: the window behind shows through (test 0.0.11)](../pictures/07-see-through-title-bar.png)

*A title bar without a background: the window behind shows through (test 0.0.11)*

![Startup Disk over Terminal, with nothing drawn but its buttons (test 0.0.11)](../pictures/08-see-through-window-over-another.png)

*Startup Disk over Terminal, with nothing drawn but its buttons (test 0.0.11)*

Two causes, one behind the other:

1. Blurred parts need the card's newest level, and that draws only when the card runs **in a process of its own**. Then the bars were blurred, but colorless.
2. Recovery holds the drawings of the **dark look** only. Programs got the light one and found nothing. One call to the window server gives every program the dark look. Title bars, titles and new tabs were right at once (0.0.14): "It's perfect", the owner said at 21:10.

![After the first cure: blurred, but without color (test 0.0.13)](../pictures/11-blurred-bar-without-color.png)

*After the first cure: blurred, but without color (test 0.0.13)*

![The hint to the second cause: "couldn't find VibrantLight.car" (test 0.0.11)](../pictures/09-the-hint-light-look-files-missing.png)

*The hint to the second cause: "couldn't find VibrantLight.car" (test 0.0.11)*

![After both: the title bar as it should be (test 0.0.14)](../pictures/12-title-bar-right.png)

*After both: the title bar as it should be (test 0.0.14)*

![A second tab, which had ended Terminal before (test 0.0.14)](../pictures/13-new-tab-works.png)

*A second tab, which had ended Terminal before (test 0.0.14)*

### Thirty seconds of black

Terminal's window opened after 2.7 s and stayed black until 31.3 to 31.5 s, whatever one did. This took most of an evening and seven guesses.

| Guess | Ruled out by |
|---|---|
| A click or key wakes it | The same without any |
| It waits 30 s for a graphics card; its code has such a wait | It didn't stand there |
| The card is ready too late | A window server started 5 s later was 5 s later with its picture too |
| It waits for "VnodeRebirth" | Its threads never stood there |
| It doesn't take the VM for a recovery system | A test in the VM says that it does |
| It waits for word that the first picture was shown | Clearing that list is refused; it wasn't the cause |
| A setting to ignore the display's readiness | No effect |

**Cause:** the window server shows nothing until it is told to begin. On a Mac the login window does that, and our base has none. A safety timer does it after 30.0 s. **Cure:** one call, without any special right: the first picture came 1.2 s after the window server's start, 2 of 2, against 30 s without, 3 of 3. It is built in since test 0.0.15.

The lesson, in that stream's words: "we read the code from the symptom's side ('what waits 30 s?') and found several such waits, all innocent. The answer came from listing everything that calls the function which switches pictures on."

### Smaller things that make it feel real

- The pointer was 10 points too low, only in windows at the top: the Mac pushes new windows below its menu bar.
- The Dock shows the app's own name and icon; the name comes from the folder of the running program.

  ![Terminal's icon with our test's name](../pictures/10-dock-wrong-name.png)

  *Terminal's icon with our test's name, before that was cured (test 0.0.12)*

- Closing the last window ended the app at first. The owner: "we shouldn't change any application behavior". Now the guest's app decides.
- A click on the Dock icon ended with error -600, though it worked: our helper then sent Cmd+N, which would be wrong in an app where that does something else. One more of Apple's services makes the real request work.

## What became of it

On the evening of 25 December Web Browser, Safari and Calculator didn't open, overlapping windows showed parts of each other, and an app's menus were missing. The night that followed is [chapter 14](14-safari.md).

- **uvm 0.0.12**, 26 December 21:58: the app as a preview for Apple silicon, a DMG beside the package. It keeps 5.5 GB of Apple's files in a folder of its own and has a button that deletes them.
- **uvm 0.0.13**, 28 December 04:29: `uvm` itself runs on Apple silicon, from one package for both kinds of Mac. `uvm recovery base` makes the base, `uvm run --rm recovery:arm64 -- COMMAND` starts a VM. On the M5 Max a whole such run takes **0.26 to 0.28 s**, *log* (`uvm-0.0.13-try-output.txt`), and what a VM writes is kept over stop and start.
- That release needed two tries. The first, on 26 December at 23:46, failed its own check: files in `/opt` were gone after a restart, because `/opt` is a link into a folder in memory. Nobody had tried that folder.
- **One fault that no Linux test could find:** on an Apple silicon Mac `uvm` first took the start program of the Intel VMM, which the package ships for the other Macs ([note](../notes/uvm-arm64-01-one-contract.md)).

GitHub's Apple silicon Macs can't start these VMs. So every start here is the owner's Mac, and nobody has seen it on another one.

What came next: [app starts counted from the click](15-app-start.md), [macOS 11 to 27](16-macos-11-to-27.md), [Intel macOS on this Mac](17-intel-on-apple-silicon.md) [all of macOS, not only recovery](18-full-macos.md), [one app out of it](20-one-app.md) and [tests without anyone](22-tests-without-anyone.md).

**Still missing:** pushing an image from Apple silicon, runners there, and an answer for Macs other than an M5 Max.
