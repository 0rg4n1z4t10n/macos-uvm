# Two silent refusals: a library cache that programs didn't get

25 and 26 December, solved. Causes found on Linux, by reading; then shown in a VM (scripts 804 and 807 of run 51899910662).

macOS's kernel shares one file of libraries among all programs. Recovery's holds 681 of the full system's 3,258, and Xcode needs 333 more. Two ways to bring them failed without a word:

- **As a layer over `/System/Library`** (script 796). The disk was mounted, and programs still got recovery's libraries: `Library not loaded … not in dyld cache`. The kernel keeps the first
  cache it got, until it's told to forget it, by a setting that only process 1 may change (`shared_region_pivot` in `vm_unix.c`, Apple's published source). The first-process stream had fixed just that
  at 06:48 on the 25th; our session used its code of 04:55.
- **As a smaller cache** without the libraries that Xcode never loads (scripts 707, 798). The VM never gave a sign of life. With the kernel's messages on it says why, over and over: `owned by uid=501
  instead of 0`. The smaller file had been made by the Mac's normal user, and the list that the VM sees passes the owner on. One line in the list, `owner root`, is the cure.

**Proof:** with the newer code the app for iPhone builds in 166 s on the layer's libraries, as fast as on a base that has them. With `owner root` the VM starts from the smaller cache; two of Xcode's
tools still end at once with it, so it isn't in use.

**Lesson:** in both cases nothing said so where we looked. The kernel's messages, switched on for one start, named the second cause at once, after two starts without them had told nothing.
