# 21. Faults that nobody sees

29 December 2026, macOS 27.3.1 on the owner's M5 Max. Rosetta, the graphics card's memory, and a boot loader for real Macs. What they share: the test before had said "all right". Figures are *reports*. Notes: [79 to 81, 84, 87, 88](../notes/apple-silicon-79-the-last-page.md), [versions-04](../notes/versions-04-m1n1-in-the-vm.md).

## Rosetta in the VM

Three days earlier the first Intel program had restarted the VM ([chapter 14](14-safari.md#app-store-ios-programs-rosetta)). We had files of the Mac's own macOS in it then and thought of a dozen causes. This time everything came from 27.3.1, and the VM restarted again. But by now a kernel's last words were kept. They named one instruction: a register of Apple's own that a VM doesn't get. Ten instructions replaced, and `/bin/echo` for Intel said its word.

Numbers were as fast as on the Mac, a system call 20 times slower. The kernel changes the memory's order at each step in and out, and in a VM each change goes through the hypervisor. Now it changes only between programs of different kinds: 3.5 µs became 0.14, below the Mac's own 0.18, and a program starts in 4.2 ms instead of 9.5. Recovery works with the same cure.

![An Intel program with a window, under Rosetta in the VM](../pictures/30-rosetta-window.jpg)

*An Intel program with a window, under Rosetta in the VM*

### "Not a number" was equal to one

We had tested 400,000 additions, threads, signals and small numbers, and wrote that Rosetta calculates rightly but for one rare flag. The owner pointed us to Project Malum, macOS on a Raspberry Pi 5. Its processor lacks all that Apple built into its own for Rosetta, so its authors had to find out what Rosetta takes from there. Of their four test programs, three found nothing in our VM. The fourth differed in 36 of 65 places: compared with NaN, every number was equal.

Rosetta takes two of Intel's flags from bits that only Apple's processors fill, and the hypervisor gives a VM neither. One, AF, hardly matters. The other, PF, says that two numbers can't be compared.

**The test that asked itself.** Our own test had read PF after 400,000 additions and found it right. It worked out the right answer with the compiler's function for it, and on Intel the compiler does that with PF. Question and answer were wrong together.

PF is worked out now, from the other flags or from the last result, only where a program reads it. All four of Malum's programs give the Mac's answers, in the full system and in Recovery. AF stays 0, without a word, and stays on the list of open faults.

## The last page

The test of all 204 apps went well for half an hour, and then everything hung, waiting for an icon. The service that draws them had crashed 18 times. We knew that crash and had put it aside, because it "starts again by itself".

Eight reports side by side showed what one doesn't: four times the damage was found while memory came back from the graphics card. Under Apple's memory guard the service lived, so nothing inside it was the culprit.

For memory that a program lends as "managed", the virtual card keeps a copy and writes it back in whole pages. A block rarely ends where a page ends. Whoever lives behind it gets their old values back.

- **The first cure** was faster and simpler and passed every test: no copy at all. Ten minutes after we had called it done, the kernel panicked under real apps.
- **The one that stayed** writes back only what the card has changed.

It is the crash that we had put down to our own power cuts on 28 December ([chapter 18](18-full-macos.md#six-stops-to-the-desktop)).

The cure has been tried with 27.3.1 and 11.7.11 only.

**The text that moved.** In 13 of 14 starts, after Finder and Siri had been opened twice, small pieces of the menu bar were noise. When a buffer is made anew at another place, Apple's framework forgets the picture that lies on it. We make that anew too, and no start since has shown noise. Whether Apple's own VMs have this we don't know; they run the card in a process of its own.

## m1n1 before Apple's kernel

The owner asked for m1n1, Asahi Linux's boot loader for real Macs, inside our VM. We expected to need a changed one. Unchanged, it needed a voice, since it speaks through another kind of serial port, and a device tree that names a version of Apple's. Then it ran, and our monitor told it to start Apple's kernel: eight of eight starts of 27.3.1's Recovery, and all of 27.3.1 up to Calculator's window.

It costs about 0.05 s and saves nothing. Version 2 cost a second more at first, waiting for a debug port over USB. Its worth would be watching the kernel from below, and for that it would have to be a hypervisor inside the VM. Apple's framework gives that level only in Arm's older form, which m1n1 isn't written for. A dead end without changing it, so we left it.
