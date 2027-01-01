# macOS 11.0.1 on a kernel made for a tablet's chip

27 December 2026. macOS 11.0.1 to 11.2.3 have no kernel for a virtual Mac. We wanted no part from another release, so we took the kernel that the same system disk holds for Apple's Transition Kit, a Mac mini with an iPad's chip (A12Z),
and joined it with drivers from the same disk. A small monitor of ours plays the few devices of that chip which the kernel asks for. Each step was read on Linux and then tried on an M5 Max.

- **The first words came at once, 1.3 ms after the start.** All 95 private registers of the A12Z that this kernel touches end up in our monitor, which keeps what is written and gives it back.
- **Each stop had one small reason, and none needed a change to the kernel.** A driver made only for Intel left an empty record. A clock rate for USB was missing from the device tree. A list of 72 bytes had 0. The interrupt controller's driver gave up
  without a word because one number was missing. For each we read, by name, what Apple's driver asks for, and gave it that.
- **The driver that fails in silence costs the most time.** The panics each took one try. The interrupt controller took three.
- **One change in memory:** the kernel waits up to 30 s for a clock chip that a VM hasn't got. We set the wait to zero.
- **The disk already held drivers for a VM.** Apple's virtio drivers for disk, network and command channel are in 11.0.1, built for Apple silicon, two releases before Apple's first kernel for a VM. They only speak PCI, so the monitor also plays the A12Z's PCI port.
- **A second processor starts through a function that the device tree names.** On the real chip that is the power manager, a large device. We looked for a small one that can stand in.
- **The same way carries further than planned.** The A12Z's kernel is still on the disks of 11.4 to 11.6, which have no kernel for a VM either. All of them join with their own drivers. So does 11.7.11, the last one, which comes only as an update of 11.5 GB: its archives are packed in pieces that can be read alone, and 61 MB of them are enough.
- A dead end: a list of clock rates, first with the wrong length, then with values the driver doesn't know. Leaving it out was right.

## The evening it answered

The first evening with the Mac back, still 27 December. Within an hour 11.0.1, 11.1, 11.2.3 and 11.6 each answered `uname -v`, on their own kernels. 11.7.11 starts and its agent answers, but Apple's small updater disk has no shell. What stood in the way:

- **A second clock wait.** The platform's driver waits another 30 s for the clock chip. Its second call after the chip's name is that wait, and it now finds nothing at once.
- **Two lists in the device tree.** The PCI driver stops without `link-state-power`. With `secure-root-prefix` the platform waits for a key chip.
- **A bug in macOS 11.0's own virtio driver.** It gives a queue three addresses and leaves out the upper half of the third. Below 4 GB nobody notices. The A12Z's memory starts at 32 GB, so the device found nothing there. Ours now takes the
  missing half from its neighbour.
- **Four bytes too few.** First commands took 0.35 to 0.42 s, 0.25 s more than on 11.3. The kernel was done after 0.1 s, then one of our own programs kept the processor busy. Its clock stood still: the kernel reads a clock rate as 8 bytes, we wrote 4,
  and the rest of the number was text that happened to lie behind it. Real time was right all along, which hid it.
- **The pin idea was a dead end.** The pin's driver takes its value through a pointer, and the call to start a processor passes a plain 1: a panic. Asked through the interrupt controller, a second processor started, but its driver signals every
  other processor with the same number. What works: a line for software alone, one per processor. The controller's driver only uses such a line if a list of bits in the device tree, `ipid-mask`, names it. All four processors then run.
- **One register cost 43,000 trips out of the VM.** The A12Z keeps the rights of pages in a register that newer processors don't know, and the kernel uses it at each change of its page tables. It only wants to read back what it wrote. A probe on the Mac
  found four registers that keep 64 bits inside the VM; `SCXTNUM_EL1` is one that no part of macOS 11 names, so the kernel's 16 uses are changed to it before the start.
- **0.1 s of waiting for word.** The PCI driver starts the link and waits for an interrupt that says it is up. Our port never sent one, so it looked again only after 100 ms. Now it sends one (not timed yet).
- **From the small tool to the real monitor.** The A12Z's devices moved into the monitor that runs all other releases. It ran at its first try on the Mac: 11.7.11's whole recovery system on its own kernel, services after 0.10 s, a first command, and with
  windows on the virtual graphics card found. The window server then ended for want of Apple's Metal driver for a VM. That is in the full system only, and it needs a library, MetalSerializer, that recovery's library cache lacks. Both are in Apple's own
  update: 1.9 MB, and the full system's library cache, 553 MB packed.

First commands with the small tool, which copies kernel and disk into memory at each start: medians of 347 ms (11.0.1), 353 (11.1) and 357 (11.2.3), 10 of 10 starts each, before the 0.1 s were found. With four processors 11.0.1 took 346 to 364 ms.


## Windows, and what they asked for

- **11.7.11 opened Terminal and Disk Utility** later that evening, with those two files in place and a fault in our own Linux linker found (it left every late library call at zero).
- **0.125 s of our own work at each start.** The monitor searched the A12Z's kernel for the places it changes at every start. All other releases have a kernel prepared once, and now this one has too: 0.4 ms on a Linux machine, the same bytes.
- **A register that programs believe in.** The A12Z lets each thread switch its own memory between writable and runnable, and the kernel tells programs so in the page they all share. The M5 lacks that register, and Safari's JavaScript ended with an
  illegal instruction. The kernel's three stores into that page now write zero. Not tried on the Mac yet.
- **No Metal before 11.4, but a plain screen.** 11.0.1 to 11.3.1 have no Metal driver for a VM on Apple silicon. They do hold Apple's driver for the plain screens of ordinary virtual machines, built for Apple silicon too, and their window server
  gives any screen without a graphics chip a compositor that runs on the processors. So our monitor now has such a screen, 136 lines, and nothing of Apple's changes. Not tried on the Mac yet. [The options](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-yqp5jv/docs/apple-silicon-windows-11.md).

- **A screen that nobody looks at.** On the Mac, Apple's driver for the plain screen started and Terminal was drawn, but on a stand-in screen inside the VM. Opening ours stopped the kernel: it then writes down where its console is, in memory that it
  has locked by that time. Two instructions less, and it opens. The window server still never tries. On Apple silicon it hands all screens to Core Animation, which only knows the interface of iPhone screens, while the search for ordinary screens
  sits unused in the library beside it. We had read that search and not who calls it. Now a program of ours in the VM copies the picture over, as a screen recorder would.
- **Answering for a register.** Writing zero into the shared page didn't help, because WebKit of macOS 11 stops without a switch, whatever the page says. So the kernel answers for the missing register: a few instructions of ours at the place where a
  program's illegal instruction arrives. The first try changed nothing. The code has two such places, and our search had found the one that only the first moments of a start use. A small program that prints what the VM believes showed it in one run.
- **Ask by trying.** The framework says that the M5 lacks `SCXTNUM_EL1`. A test with two VMs and 44 processors on 18 cores kept every number in it. So the change that keeps the A12Z's register inside the VM had never been in force on the M5, and with it
  the kernel stops early, cause unknown.
- **Real pictures and a browser window.** Late that night Terminal and Disk Utility showed real pictures on 11.0.1 (2.3 s from the click), Terminal on 11.3 too (1.3 s), and Safari opened its window on 11.7.11.
- **Safari on the other two.** 11.3's kernel for VMs keeps nothing per thread for the missing register, so our instructions keep the numbers themselves. On 11.0.1 Safari waits for the key store of a security chip that a VM lacks. We looked for a way
  to end the wait, and found that Apple's own key store driver of that release registers itself without the chip. It only wasn't among the drivers we had joined. Both work in our Linux tests, not tried on the Mac yet.
- **The driver that lacked one file.** Pedro asked whether 11.4's graphics driver couldn't simply be reused. We had written that 11.3 has no driver for a VM's graphics card. Read again, name by name, 11.3 has all of it but one file: the kernel half, the
  screen of the kind the window server wants, and every library. The kernel half even names the file that is missing. For 11.0.1 to 11.2.3 the answer is the other way around: the drivers would fit only if three of Apple's shared kernel parts came along.
  Nothing mixed was built. [The options](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-yqp5jv/docs/apple-silicon/graphics-before-11.4.md).

- **Everything on the table.** Pedro took all limits off for one question: can 11.0.1 to 11.2.3 draw with the Mac's graphics chip? Two answers of ours fell the same night. The kernel half does fit, if the two shared parts under it come along, and nothing
  else in a VM uses those. And the screen's calls hadn't changed their numbers: we had counted the filled places of a table that has gaps. What had changed was one record, 16 bytes longer since 11.3, and 25 instructions lengthen the older one.
- **A second of waiting that Apple forgot.** On 11.3, 11.4's one Metal file drew with the graphics chip at once, but the screen came two seconds late and the window server had stopped looking. 11.3's driver never wakes those who wait for the chip, so each
  wait runs into its limit of one second. 11.4's has the call. That's the reason to lend all four drivers of 11.4 and not only the missing file.
- **The file was there once.** The first three betas of 11.3 have the Metal file that 11.3 lacks. The fourth doesn't. Apple took it out.
- **A picture for a screen that saves power.** On 11.7.11, Terminal now and then went black or back to an older picture. The window server hands over an idle picture 50 ms after the last change, with a mark, for screens that can show it again by themselves.
  Nobody draws it in a VM. 15 of 31 pictures in one recording were such. Five instructions leave them out. Not tried on the Mac yet.
- **Terminal on 11.2.3, drawn by the graphics chip.** Apple never shipped a graphics driver for a VM in that release. With 11.4's four drivers in its own kernel, it draws Terminal on Apple's own screen in 11 of 11 starts, 3.05 s after the click. 11.3 does it
  in 9 of 9, 1.5 s after the click. One more surprise on the way: Apple's drawing library judges by the A12Z's chip number that pictures may be compressed, in a form that the borrowed Metal file refuses. Apple has a switch for that.
- **Two libraries, not two gigabytes.** Pedro asked whether we couldn't add just the missing libraries to recovery's cache instead of using the full one. We had taken the full cache for granted. The list came out at two libraries with 0.2 MB, the same two
  in every release from 11.0.1 to 11.4. They exist only inside the cache, so a program of ours turns them back into ordinary files.
- **Undoing a cache.** A library in the cache has lost its names: pointers are bare addresses, texts lie in one shared place, code takes shortcuts. The first run refused both files, because C++'s tables are pointed at 16 bytes past their start. The second passed. A second
  program that reads the result by itself found no difference in meaning in any of five releases. And each page that went in could be traced to the trust list that Apple signs.
- **The check that compared the wrong thing.** On the Mac the two files loaded, and then 11.4's Metal file crashed. Our check had proudly found the library's list of names "the same as in the cache". It mustn't be: the data had moved, and the list says where it is.
  With that put right, the two small files do the work of a 2.4 GB cache on 11.3 and 11.0.1.
- **The helper that was never faster.** For a day the picture copied by our helper beat the graphics card by half a second. Pedro asked for the reason. It was our own test script, which emptied a folder before each start and with it the shaders that the Mac had compiled for the card.
  Kept, as the app keeps them, they leave 50 ms between the two, and once Terminal runs, the card needs a quarter of the processor time. An explanation written before measuring would have been about something that didn't exist.
- **Black corners, and a question that Big Sur answers wrongly.** Rounded corners need the color that's already behind the window. macOS asks the card whether a shader may read the picture that it's drawing on. In macOS 11 Metal's common answer is no, and nobody gives a better one for the VM's card.
  So the system falls back on a way made for Intel Macs, which does nothing on Apple silicon, and reads black. With the answer yes, the corners are right.
  The cure fits in 4 bytes of the card's own file, where an answer that nobody asks for becomes the missing one. It worked on the Mac the first time, on 11.3 and 11.0.1.
- **A plan that a version number turned around twice.** For full macOS, Apple's own installer looked like the first step. Then it turned out that it can't run in our sandbox, and that 27 asks for a newer part of macOS on the Mac. So we build the disk ourselves, with the tools on Apple's own restore disk.
  One look at the Mac then showed that it has the newer part. The order stayed, for the sandbox alone, but the first reason was a guess that one number refuted.
- **The first full system disk of our own.** 57 seconds of Apple's own tools in our VM, and the seal of 27.3.1's system volume was the one that Apple signs, over 3 million records. One byte more in one file, and there was no seal.
- **The smaller cache isn't simply a part of the larger one.** Pedro asked. Recovery's has two or three libraries that the full system lacks. All others are the very same builds, which is what makes the borrowing between them safe.

Read for this, nothing copied: QEMU's description of its standard VGA and `bochs-display` devices (docs/specs/standard-vga); VESA's E-EDID standard; Apple's XNU source 7195.50.7.100.1; Asahi Linux's documents and drivers for the interrupt controller, PCI port and pins; m1n1; Zhuowei Zhang's start of an A12Z kernel in QEMU.

# Two other finds of the same day

- **A protected start disk that wasn't one.** With every check on, macOS 12 to 14 refused programs, because process 1 has to tell the kernel that "/" is protected before anything else runs. Our first program now does so, with Apple's own call.
- **Safari on 14.6.1 lost its page helper,** because a folder that the system expects to be a disk of its own, Preboot, was a plain folder in our VM. An empty disk in memory at that place was enough.
- Still open: in macOS 13 the Return key does nothing in Safari's address field. A library that recovery lacks is part of the reason, and it may be Apple's own fault.
