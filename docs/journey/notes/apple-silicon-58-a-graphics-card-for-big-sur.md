# A graphics card for Big Sur: 11.3's own driver, then 11.4's

28 December 2026, all in test VMs. macOS 11.4 is the first release with a complete graphics driver for a VM on Apple silicon. The ways that exist and what each changes are in the document "Drawing with the graphics chip on macOS before 11.4". This is how the first picture came about.

**11.3 has the kernel's half and lacks the file that programs load.** With 11.4's file, filling, computing and drawing were right at once, and the screen stayed black. Three faults lay on top of each other:

1. **Nobody was woken.** Each wait for the card lasted exactly one second, its limit. 11.3's driver notes that the card is done and never wakes who waits; 11.4's makes that one call. The call was added in the VM's memory.
2. **The wrong owner.** In one message to the Mac, 11.3's driver names the kernel's own memory as number 1. The Mac's side knows only 0 there and refused each new picture, without a word that reached us.
3. **A picture for an idle screen.** Now the window server showed something, black in 5 of 8 starts. It keeps an empty picture for screens that save power by themselves, and presents it when nothing moves. The VM's screen shows what it's given. With the property taken away, 6 of 8 starts had their picture.

6 of 8 isn't a driver. So the second way was tried: 11.4's four drivers in 11.3's own kernel. The first two faults don't exist there, and with the idle picture left out it was 9 of 9.

**The same four drivers in 11.2.3 and 11.0.1** needed two more finds:
- Their library hands over 612 bytes for a new picture, the driver takes 628. The window server drew, and each picture was refused. A few instructions lengthen the older record.
- The window server ended itself when it opened the screen: a picture of 3024 points had rows of 3072 bytes instead of 12288. QuartzCore looks up the chip by its number, finds an A12Z and asks for compressed pictures, which 11.4's file refuses. Setting the two switches in the job's environment changed nothing, because this part of the library reads them only from the system's preferences. There they work.

11 of 11 starts on 11.2.3, 10 of 10 on 11.0.1.

**Dead ends worth knowing.** Ending 11.2.3's window server by hand stops the whole VM, not looked into. The interrupt that seemed to be missing wasn't: the Mac's side raised it each time. And an unlucky order of tries, the bundle first and the drivers later, hid for two hours that the third fault was in the picture and not in the card.
