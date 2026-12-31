# Counted twice (31 December 2026)

With 11.4's graphics drivers in macOS 11's Recovery two things were left: the service that makes icons ended again and again, and DiagsLoader's window stayed empty if another app had run before. Pedro opened a session on his Mac for both. Both had a guess in the notes, and both guesses were wrong.

**The icons.** The guess: a wrong pointer signature, because 11.4's files are made for signed class pointers. A small program of ours waited for the service in the VM and took its fault. The jump went through a pointer to address 0, and its place in the library's table had a name: `MPSSupportsMTLDevice`. Core Image asks a framework that Recovery doesn't have, without looking whether it's there. On this chip a signed jump to nowhere reports itself as a wrong signature. We answer the question with "no", in two instructions.

**The empty windows.** The guess: large pictures in many small pieces of memory. The way to the cause:

1. DiagsLoader passed on a smaller screen. So size matters, but how?
2. A test program with windows of growing size: all full, up to the whole screen, as the first app. After four other apps: full at first, then empty, and from then on **small ones too**. So something ends for good, and it's not the large window's fault.
3. With 3 GB of memory it came at once, with 5 GB later, with 8 not at all. But 3 GB were free each time.
4. The Mac's side: every job of the card done, every surface found, no error. The VM's kernel log: nothing.
5. A program that asks the card itself and reads the answer, which the window server never shows: **"Insufficient Memory"**. After 80 pictures of 17 MB, a third of 4 GB, and for every program after that.
6. The names of the driver's functions are in Apple's kernel file. One of them asks for the room, which adds the size to a count, and then adds it once more. Its counterpart takes it off once. In 27.3.1's driver the second addition is gone.

One instruction less, and all windows stay full.

**On the way** the VM died from something else: macOS 11 panics when its memory runs full, because it packs memory with an instruction that only the chip itself has. An argument in Apple's public source promised to avoid that and didn't. The kernel has the ordinary way built in, for chips without the instruction, and now takes it.

**Also learned:** the session can't open disk images, so the app can't make its disks there. A VM of 27.3.1 made them instead, 21 seconds each.

**What it teaches:** a program that fails silently has to be replaced by one that asks the same question and prints the answer. An hour of looking at the window server from outside said less than one line from a small test program.
