# Two calls out of the VM for each pointer

27 December 2026, the owner's M5 Max on mains power, in a sandbox, load 5 to 7 of 18 processors. The power mode can't be read from there. macOS 26.7.2 on the Mac, 27.3.1's recovery in the VM.

launchd's first small task took 0.21 s at every start, and always the same 0.21. A wait would vary more. We looked at it every 7 ms: it was reading the description of each class in macOS's libraries, 24,240 of them.

**First cure: say that nothing is missing.** A full macOS marks its library cache as complete, and programs then skip that check. Recovery lacks some libraries, so the mark isn't there. We looked through all classes: only four, in three
libraries, really miss something. So we set the mark, took the three libraries out of it, and signed the changed parts anew. It worked at the first try. launchd took 0.2 s less, and Terminal 0.1 s more.

**Second cure: do it early.** The cost had only moved. Whoever first touches a page of the libraries' data pays for it. So an idle processor touched the 18,600 pages that a start needs, while launchd was still busy. Terminal's picture
came after 2.0 instead of 2.35 s.

**Then the right question: why does it cost so much?** 16,500 of the pages took 0.2 s together. The other 2,058, all of them data, took 0.8 s: 0.4 ms for one page of 16 KB. That's no reading and no copying.

These pages hold pointers, and Apple's processors sign pointers. Each program may have keys of its own, so when the kernel fills such a page it switches to the program's key, signs one pointer, and switches back. On a real Mac a switch
is a few instructions. A VM isn't allowed to touch the keys, so Apple's kernel for VMs **calls out of the VM** for it, twice for each pointer. Apple's public framework has no answer to these calls. It says "refused",
and the kernel goes on as if nothing had happened. We had known that since the first test app and had written "all programs share one set of keys" in our notes. We never asked how often it calls.

So our loader now puts "the answer is 0" where the call was, in ten places.

| Middle of eight starts, ms, in turns | With the calls | Without |
|---|---|---|
| The first command | 135 | **104** |
| launchd and the window server | 870 | 443 |
| Terminal, up to its first window | 697 | 471 |
| From the click to the picture | 2342 | **1681** |

**What became of the two cures:** nothing. Without the calls the mark in the library cache is worth 0.02 s, which isn't worth changing a file of Apple's. The early touching wasn't tried again.

**A bonus:** each program can have its own keys for return addresses again. That takes a call as well, but only when the kernel changes from one program to another. It was off because everything seemed to cost time. Now the two
ways take 1678 and 1681 ms.

**What we take from it:** a cost that is always the same is work, not waiting. And when two cures only move a cost around, neither has found its cause.

**Not proven yet:** the gain in the app itself, outside the sandbox. Other Macs.
