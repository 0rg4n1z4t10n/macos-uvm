# A whole Intel macOS on Apple silicon

28 and 29 December 2026.

Until now only Apple's recovery systems ran: small, read-only by design, made for one job. A whole Intel macOS is 489,250 files in one package of 7.5 GB, inside a disk image, inside another package.

**What Apple's installer does, and what we need of it.** Its installer wants a Mac that it knows, a restart, and services that a VM hasn't got. What it does with the system itself is small: unpack one package, copy a template for the second volume, make a cache. So the recovery in the VM does just that, with Apple's own tools: `newfs_hfs`, `ditto`, `update_dyld_shared_cache`, `kextcache`. We guessed 10 to 25 minutes. It took 108 seconds.

**The first desktop** came in the first try, forty seconds after the start; the second start had it within ten.

**Three things went wrong around it:**

- Apple's `pkgutil` calls every package "invalid" inside a sandbox, Apple's own too, since it can't ask the service that knows the roots. 7.7 GB were thrown away. Now a script checks the same chain by itself, up to Apple's root by that root's own sum.
- In the middle of the desktop stood a question: "The disk you inserted was not readable by this computer." That was our own small disk, which carries the agent's commands. Apple's disk service is public source; it asks only about disks on which it knows nothing. One table of partitions with a kind that Apple itself keeps out of sight, and it's quiet.
- Terminal wouldn't open. The user had number 502, and our test spoke to 501.

**A find on the way back in time.** The start script of every recovery from 10.7 to 10.12 calls a file that doesn't exist on it: a hook for Apple's own network installations, right after the window server. A program under that name comes up in place of the language window, and nothing of Apple's needs a change.
