# 18. All of macOS, from 27 down

28 December 2026, 03:28 to 19:39 UTC, on the owner's M5 Max, and 11.7.11 on the 29th. Everything before this chapter ran Apple's recovery system. The owner's rule for the whole one: start it almost unchanged, and give each change its reason. Speed comes later. Notes: [62 to 70](../notes/apple-silicon-62-apples-seal-without-apples-installer.md).

## The seal

macOS's system volume carries a seal, a tree of checksums over every file, whose topmost hash Apple signs. Apple's image holds the volume without it; an installer makes the seal on each Mac. We build the disk ourselves, so this was the first question, and it has a clear answer: the hash is Apple's, or it isn't.

It is. Our recovery VM, with the tools on Apple's own restore disk, seals 27.3.1's system volume in 46.5 s, and the tool finds the hash that Apple signed. With one byte added to one file it refuses. Neither an installer nor Apple's copying tool is needed.

## Six stops to the desktop

| Stop | Cause |
|---|---|
| The kernel takes the wrong volume and finds no `launchd` | Apple's boot program tells it which one. We start the kernel ourselves, so we have to say so |
| "could not authenticate personalized root hash!" | Skipped at first by one jump; the honest way came in the evening, below |
| The system's libraries aren't there | They come in an image of their own. In 27 they are also found as plain files in its place |
| `launchd` gives up before its services | It wants the small volumes of a helper partition |
| Our own program is ended at its start | It asks for rights that only Apple's programs may have. Its checksum goes into a list for the kernel |
| A black screen, for ever, without a word | The window server waits for the clock service, and that names its clock after a network card. The VM had none |

05:41 `launchd`, 05:46 the first command with 179 processes running, 06:12 the desktop.

![macOS 27.3.1 in our VM: Dock, Finder and Terminal](../pictures/25-macos-27-desktop.jpg)

*macOS 27.3.1 in our VM: Dock, Finder and Terminal*

Setup Assistant came back at every login, whatever we wrote into its settings. The login window's log had the answer: it goes by a setting of its own.

**A crash that led us astray.** The program that draws icons crashed at nearly every login, with signs of damaged memory. That looked like our graphics card writing where it shouldn't. We took our changes back one by one, then all together, then all processors but one: it crashed each time. On a freshly made disk it didn't, so we blamed our own power cuts, which three cuts on purpose didn't confirm. A day later the crash came back, and [it was the graphics card after all](21-faults-that-nobody-sees.md#the-last-page).

![Setup Assistant's window, scrambled](../pictures/24-scrambled-window.jpg)

*Setup Assistant's window, scrambled: 2 of about 45 starts, cause unknown*

## 26 wants a ticket

26.6.2 sealed just as well, and then `launchd` found no libraries. In 26 it looks for the machine's ticket first, the signature that Apple's installer asks for. A link in the system volume broke the seal, and the kernel stopped, as it should.

So the VM went the way that a Mac goes and asked Apple's signing service, with a machine number that we make up and nothing of the Mac it runs on. Six requests came back with "STATUS=8, An internal error occurred". That says nothing, so we stopped asking and compared the request with what two open programs send. Five things were wrong. The next one was signed, and so was every one after it, even for 14.6.1.

Then the kernel said "successfully validated the payload and the manifest". Login window at 17:11, desktop at 17:29. **Apple's check needn't be switched off where one can simply pass it.**

**The jump is gone too.** The kernel had refused a ticket for the system volume as well. Its messages told why: it doesn't want one. On a Mac the firmware has checked the signature by then and hands over the hash. The right form is the whole of Apple's record, 208 bytes, in one entry of the hardware description. Since 17:40 the kernel of 26 and 27 checks the seal by itself.

## Down to 12

- **14.6.1**, 17:58, at the first try. **15.6.1** soon after. Both showed a plain grey desktop. Their backgrounds are films, so we said that our graphics can't show video. QuickTime Player in the VM played the very same film. Our picture came from the moment of the shutdown, when macOS has already taken the background away.
- **13.6** waited ten seconds and gave up on its libraries. The part that checks tickets first waits for a settings store to report, and our VM has none. Skipping that step brought the login window, where nobody could log in: the same store was missed there again. Two words now say that the store is there.
- **12.6.1** didn't find a small volume that was there. In macOS 12 a disk other than the start disk stays hidden from programs until all drivers have settled. On a real Mac everything lies on one disk. One word makes it visible; a single disk will be the better cure.

![macOS 14.6.1](../pictures/26-macos-14-desktop.jpg)

*macOS 14.6.1, the vineyards of its film*

![macOS 12.6.1](../pictures/27-macos-12-desktop.jpg)

*macOS 12.6.1*

## 11.7.11, on a machine from 2020

Apple offers it only as an update, so its system volume was put together from Apple's pieces and sealed with Apple's own tool. **The seal's total isn't Apple's**, though every sum, size, owner and mark of 1.9 million files is. For 11.3 the same way gives Apple's total exactly. The cause isn't found; the kernel checks the volume against its own total.

Then seven things stood between that and a login on 29 December, 02:05. Among them: a helper disk copied from 27.3.1, which an older system can't read; a mark that says "built-in disk"; the start disk's name; the year 1970; and 42 seconds of waiting for the chip's own cipher, which also held up every password. The desktop comes after **3.0 s** (2.9 to 3.7, five starts), the quickest of all full systems.

![All of macOS 11.7.11](../pictures/32-macos-11-desktop.jpg)

*All of macOS 11.7.11*

## How long they take

As of the evening of 28 December. Since then the first command is far quicker, and 27.3.1's desktop too: [chapter 20](20-one-app.md#the-full-system-sooner).

Seconds from the VM's start, a user who had logged in before, middle of five starts (six for 26.6.2), *log* but for the first row (`full-versions/*-times.txt`, counted again for this page):

| | First command | Dock | Finder | Desktop's picture, lowest to highest |
|---|---|---|---|---|
| 27.3.1, *report* | 2.0 | 5.4 | | 6.6 |
| 26.6.2 | 2.2 | 4.2 | 5.1 | 7.7 (6.3 to 8.8) |
| 15.6.1 | 2.4 | 3.7 | 3.8 | 5.8 (5.1 to 6.3) |
| 14.6.1 | 2.3 | 3.2 | 3.6 | 6.0 (5.6 to 6.3) |
| 13.6 | 2.7 | 3.1 | 3.2 | 5.3 (5.1 to 8.1) |
| 12.6.1 | 0.64 | 2.6 | 2.7 | 4.3 (4.3 to 4.8) |

12.6.1 is the only one without library images to check before process 1 goes on. Whether that is the reason isn't measured.

## What we still change

Not one file on the system volume differs from Apple's. What does differ in 27.3.1: System Integrity Protection and the check of signed pages are off, as in our recovery, the libraries lie as plain files, a helper partition is a disk of its own, and our program stands in a trust list. For most of these a clean way is known and written beside them in [full-macos.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/apple-silicon-boot-wmwqgu/docs/apple-silicon/full-macos.md).

## Open

- In about a quarter of 27.3.1's starts the Apple logo stays for 14 to 22 s. The login window waits for a job on the graphics card.
- The first build of each version. 14.0 starts since 29 December; 16 of its app tests fail.
- A real settings store in the VM, in place of the words for 13.6 and 12.6.1.
- `uvm` itself can't start such a system yet. The test app can, from a window, from the download to the desktop: 26.6.2, 14.6.1, 13.6 and 12.6.1 have done all of it.
- One app of such a system without its desktop: [chapter 20](20-one-app.md).

The final goal, in the owner's words of that afternoon, is every macOS ever released since 10.0.0.
