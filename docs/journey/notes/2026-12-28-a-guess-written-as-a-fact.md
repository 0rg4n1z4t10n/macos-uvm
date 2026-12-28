# A guess written as a fact

*Intel macOS on Apple silicon, 28 December 2026*

macOS 10.15's windows stop at a driver of Apple's that asks the Mac's system controller for two values. In our VM it got none and stopped the system. Our page said why: an Apple silicon Mac has no such values.

Nobody had looked. The VMM had asked for them, inside a sandbox that we had written ourselves and that lets no program near the controller. It would have failed the same way on a Mac that has them. The answer we expected came back, and so we didn't ask what else could have caused it.

Pedro read the line and knew better: Apple silicon Macs hold both. And he knows the subject. In 2022 he sent QEMU a patch that asks the Mac's own controller for them.

So the VM is to get them from the Mac it runs on, as our Intel version always has. A small program asks, outside the sandbox, started by the owner of the Mac, and says only whether the values are there. While writing it we found a second reason why asking could have failed: these Macs have several services of the class that Intel Macs have once, and only one of them answers for keys. Our code took the first.

Then the program ran on his M5 Max, and the controller said "no such key", twice. Our guess had been right about the answer, and still not about the reason. Pedro came back with a third thing: the output of Asahi Linux's m1n1, running in place of macOS on an Apple silicon Mac, with both keys read. m1n1 doesn't ask what a key looks like before it reads it. Apple's driver wants that question first, and that is the one the controller answers with "no such key". So the program learned to read without asking first, in four ways. The M5 said "no such key" to all of them. Pedro didn't believe it: maybe macOS was blocking the question.

That could be looked up. We read Apple's driver in the kernel for his Mac. It lets the question through and passes the answer back, and when it does refuse something, it says so in other words. Then a third version of the program asked with a control: a key that every Mac has, a key that we made up, and the two. The first came back fine. The two were answered exactly like the made-up one, and the controller, asked to name all of its 3,796 keys, named none that begins with OSK. That should have been the first version. An answer of "no" means little until one has seen a "yes" and a certain "no" beside it.

What m1n1 saw, on whichever Mac it was, stays unexplained. The VM asks the Mac first, on every Mac, and for one like this its user names a file that holds the keys. With that, 10.15's driver was satisfied on the M5, and the first window came.

What stays: the values come from the Mac or from its owner, never from us, and they don't appear in anything we publish.
