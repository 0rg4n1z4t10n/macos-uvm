# Parts of another macOS, and a program for iPhones (26 December 2026)

**The question.** Recovery lacks the App Store, what iOS apps need, and Rosetta. The Mac that runs the VM has all three. Can the VM borrow them?

**The App Store, no.** The Mac ran macOS 26.7.2 and the VM 27.3.1. The App Store of the older one asks a library of the newer one for a function that's gone, and ends. Apple keeps such libraries
for its own programs of the same release only. So the parts have to come from Apple's own download of the VM's version, and the 7 GB copy went away again.

**An app with UIKit, yes.** `UIKitSystem`, the program that gives iOS apps their scenes on a Mac, runs in the VM as a job of launchd. Our own small UIKit program, marked for Catalyst, then opened a real
window. Marked for iOS, the kernel refused it without a word in its log. The reason stands in Apple's public source: whoever starts an iOS program has to say so, and else the exec fails with "wrong
platform". Told so, it ran until one of the first libraries missed an application identifier in its signature.

**Intel programs, not yet.** The kernel looks for a dyld that has a part for Intel. With one that holds both kinds, it loaded the program, the Intel dyld and Rosetta's runtime. Started suspended, all of it was
there for three seconds. At the first instruction in user mode the whole VM started again, even when that instruction was only a call to exit. Its last words went to a file on the Mac that the session
can't read, so the next build brings them along.

**The memory order that Rosetta needs is there.** Intel processors keep the order of writes, ARM ones don't have to. Apple's processors can switch to Intel's order, and Hypervisor.framework lets a VM do that. A
test with two threads saw 35,045 of 2,000,000 rounds out of order without the switch and none with it. Whole numbers took 287 ms with it and 267 without, one run each.
