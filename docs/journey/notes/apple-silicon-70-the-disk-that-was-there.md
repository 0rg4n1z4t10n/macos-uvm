# The disk that was there

2026-12-28, Apple silicon, macOS 12.6.1

12.6.1's kernel started, checked the system volume and mounted it. Then Apple's `apfs_boot_util` looked for a small helper volume, "xART", didn't find it, tried for half a minute, and process 1 gave up.

The volume was fine. The same program found it in a small system of ours under the same kernel, and inside a running 13.6. So we put a script in the program's place, on a copy of the disk, that listed what the kernel knew at that very moment. The volume was in the list, with the right name and role. macOS 12 still lets `dtrace` look at a system program, and it showed the kernel naming five volumes to the program. A count of the kernel's objects said nine.

One bit told them apart. It means "keep this from programs", and Apple's published source explains it: in macOS 12 a disk that isn't the one the system starts from stays hidden until all drivers have settled, and the last of them settles only when a service runs that starts much later. On a real Mac that doesn't matter, because the helper volumes lie on the same disk as the system. We had put them on a second one. In our small system the root wasn't a disk at all, so nothing was hidden.

One changed word in the kernel's memory leaves every disk visible, and 12.6.1 comes up. One more change was needed: AppleImage4's own description says not to start it before a settings store is there, the store from the note before this one.

What we took from it: "not found" and "not there" are two different answers. And the layout of a real Mac's disk, with everything on one, is the better fix. It needs no change in the kernel.
