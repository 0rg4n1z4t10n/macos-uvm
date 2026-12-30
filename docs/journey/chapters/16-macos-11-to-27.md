# 16. macOS 11 to 27 on Apple silicon, and a graphics card for 11

26 December 22:40 to 28 December 06:00 UTC, on the owner's M5 Max. The systems here are Apple's recovery systems; the whole macOS is [chapter 18](18-full-macos.md). Figures are *reports* unless marked. Notes: [versions-01 to 03](../notes/versions-01-apple-silicon-12-to-27.md), [virtualmac1-01 to 04](../notes/virtualmac1-01-a-kernel-in-the-wrong-folder.md), [apple-silicon-28, 32 to 34, 45 to 61](../notes/).

## 146 kernels, read on Linux

Until 26 December only macOS 27.3.1 had started on our monitor on Apple silicon. Before asking for a Mac, we looked at every version that Apple still serves, on GitHub's Linux machines, without running anything: 146 builds from 12.0.1 to 27.3.1 hold a kernel for a virtual Mac, and our loader found its places in all of them. 12 and 13 wouldn't have started. They read their arguments from another place and use older interrupts.

**Sixty of sixty, and still wrong.** Twelve versions then answered our first command, 60 of 60 starts. One thing didn't fit: 13 to 15 took 1.8 to 2 s, the others 0.13 to 0.35. Following those 1.65 s showed that nothing in `/dev` worked there. `echo` needs none of it, so the test had found dead systems alive. The kernel's Sandbox asked whether this is a restore system, and nobody had told it. One word before the start, and 14.6.1 went from 1,810 to 138 ms. The test now works in a shell and keeps a file.

**A shell that hung** in 12 and 13.0: those kernels expect a bit of the processor that M1 and M2 have and the M5 hasn't. No Mac with this chip ever ran them.

First commands in the twelve versions, first timing, *log* (`step-1-five-starts-each.txt`) for the oldest: 12.0.1 129 to 134 ms and 12.6.1 138 to 143, from the second start on.

## "macOS 11 has no kernel for a VM"

That is what we had written, after looking through the boot files of 33 builds. The owner asked about a name they had found, VirtualMac1,1, and whether it leads to macOS 11. The name itself led nowhere: it is the first name of today's VirtualMac2,1, in a single beta. The look beside it found the kernel. **11.3 and 11.3.1 have it on the system disk inside the image**, where nothing starts it, with 182 of the 190 drivers that go with it. A search that finds nothing has to say where it looked.

Apple never joined that kernel with its drivers, so we wrote the program that does, 780 lines. The test was a kernel that Apple did join: 65.5 MB in 343 parts, at first tens of thousands of places wrong, at the end none.

On 27 December at 16:43 11.3 wrote its first line, 14 minutes later it answered commands, 38 of 38 starts in 110 to 122 ms.

## A kernel made for an iPad's chip

11.0.1 to 11.2.3 have no such kernel, nor have 11.4 to 11.7.11. The owner's rule is one release per VM. But the same disks hold a kernel for Apple's Transition Kit, a Mac mini with the A12Z of an iPad, and Apple's own drivers for a VM's disk, network and command channel. So nothing is mixed: one release's kernel, its own drivers, and a machine that looks like the A12Z where the kernel looks.

The first words came 1.3 ms after the start. By 20:47 11.0.1, 11.1, 11.2.3, 11.6 and 11.7.11 answered, middles of 140 to 143 ms, 10 starts each. What stood in the way, one stop after the other, most without a word:

- The kernel reads a clock rate as 8 bytes, we wrote 4. The rest was text that lay behind it.
- macOS 11.0's own network and disk driver leaves out half of an address. Nobody notices below 4 GB; the A12Z's memory starts at 32.
- A second processor needs a signal line that the kernel uses only if a list in the hardware description names it.
- It waited 30 s for a clock chip, twice, and 0.1 s for word that a link is up.
- The time was 1970.

## One bit that Apple found later

With windows, 11.3 froze after a second or two of scrolling, with 2, 3, 4 and 6 processors always, with 1 and 8 never. The queue in the frozen window server's memory held work, and the count of workers on their way was 0. In Apple's `libdispatch`, one instruction doesn't say that its order matters, so two processors can each see the other's old state. In 13.0 and later the same instruction has its ordered form, `ldadda` for `ldadd`. Apple had found it too, and cured it with one bit. Our app sets that bit in 11.0.1 to 12.6.1.

A test program of ours made the same calls 200,000 times and never met the fault. We still don't know why.

## Three million stops

Terminal took 2.4 s on 11.0.1 and 1.0 on 11.3. Our monitor counted why the processor left the VM: 3,239,472 times in 6 s for registers of the A12Z that newer chips don't have, against 4 times in 11.3. The kernel only wants to read back what it wrote. Four registers that the processor does keep for each VM take their place now: 2.41 to 1.02 s on 11.0.1, 2.34 to 1.04 on 11.7.11.

## Windows without a graphics card

11.4 is the first macOS with a complete driver for a VM's graphics card on Apple silicon. The older ones got a plain screen, a piece of memory. macOS found it, started its driver, and left it black: the window server draws only for the screens of Apple's own chips and otherwise for an imagined one. A helper of ours in the VM copies that picture over. Terminal came after 1.3 s on 11.3 and 2.3 on 11.0.1.

**The rule that lied.** For a while we had reported times for windows that were black. Our clock had a second rule for dark windows: after five seconds any picture counts. Two figures were taken back. A window now counts as seen when somebody has looked at the picture.

## 11.4's drivers in older systems

The owner then lifted the rule for one question, in test VMs only: "Don't discard any option". [Every way](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-yqp5jv/docs/apple-silicon/graphics-before-11.4.md) is written down, seven of them.

11.3 lacks one file of the driver. The first three betas of 11.3 have it, the fourth no longer does, so Apple took it out. With 11.4's file, drawing was right at once and the screen stayed black: 11.3's driver never wakes who waits for the card. With all four drivers of 11.4 in the release's own kernel:

| | Terminal on the screen, drawn by the Mac's graphics chip |
|---|---|
| 11.3 | 9 of 9 starts |
| 11.2.3 | 11 of 11, later 10 of 10 with the final form |
| 11.0.1 | 10 of 10 |

Two answers of ours fell that night. We had said that the drivers don't fit 11.0.1 to 11.2.3; they do if the two shared drivers below them come along. We had said that the calls had changed their numbers; we had counted a table with gaps.

**Two files instead of 1.8 GB.** Metal needs two libraries that recovery's library cache lacks, so we had used the full system's cache. The owner asked whether one can't add just those. One can, as ordinary files, 0.4 MB. The first pair loaded and crashed. Our check had compared a list of names with the original and called it right because it was the same. It mustn't be: the list says where things are, and they had moved.

**Black corners.**

![Terminal on 11.3 with the graphics card: black squares at the corners](../pictures/20-macos-11-black-corners.png)

*Terminal on 11.3 with the graphics card: black squares at the corners*

Rounded corners need the color behind the window. macOS asks the card whether a program may read the picture that it is drawing on, and in macOS 11 the VM's card says no. Four changed bytes in the card's own file say yes.

![The same with the four bytes](../pictures/21-macos-11-corners-cured.png)

*The same with the four bytes*

**The helper that was never faster.** For a day our copying helper beat the graphics card by half a second. The owner asked us to write down why a card should be slower. It isn't. Our test emptied a folder before each start, and with it the compiled graphics programs that the app keeps:

| 11.3 | Helper | Card |
|---|---|---|
| Click to Terminal's picture | 1.05 s | 1.10 s, and 1.54 with the kept programs thrown away |
| From written text to the picture | 60 to 68 ms | 42 ms |
| Processors busy while text scrolls | 0.82 | 0.21 |

On 30 December the owner decided: 11.4's drivers are on by default, documented, and can be turned off ([chapter 22](22-tests-without-anyone.md#borrowed-drivers-on-by-default)).

## Safari

It opens on 11.7.11 (about 4 s, 1.6 after the registers were moved), 11.3 (1.89 s) and 11.0.1 (3.58 s). For 11.7.11 it needed an answer for one more register of the A12Z, with which a page changes from "write" to "run" for JavaScript. It took three tries, because the first two answers were right and never used. Pages in 11.7.11 showed boxes for letters until the font server was started, which recovery runs under a name that has nothing to do with fonts.

Still wrong on 28 December: Safari on 12.0.1 opens and shows no page, and on 13.6 the Return key does nothing in its address field.
