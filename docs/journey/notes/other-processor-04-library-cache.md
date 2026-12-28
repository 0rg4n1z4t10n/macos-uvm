# A cache of libraries for a recovery that has none (28 December 2026)

**Found:** Apple's Intel recoveries of 10.9.5 to 10.15.7 have no cache of the system's libraries, so every program links hundreds of files itself. On an engine that translates code this counts twice, as each program has the same code at another address. Apple's own tool for making the cache is in each of them.

**Where Terminal's start stood that evening**, from the VM's start to its window on an M5 Max: 125 s, 36, 15.5, 7.8, and 7.0 with the drivers already linked into the kernel file.

**What went wrong on the way:**
- Fixed addresses for all programs, meant to make the last start's translations fit again, changed nothing. Without a cache of libraries there is nothing that programs share.
- The tool's way of searching the disk finds no library in 10.15: it writes paths with two slashes. We gave it a list of files instead.
- It took 287 libraries and ran out of room, since it leaves out every library that names a missing one. Its source told us that this holds for those that may be missing too. Empty ones in 96 places cured it.
- The first cache that worked made Terminal slower, 10.0 s. We had told the tool that the libraries' files are gone from the disk. They weren't, and a file that is there goes before the cache. The first figures we were given looked like a gain, because they counted from the moment that our test began to wait and not from the VM's start.

**Lesson:** one clock for all rounds, from the VM's start, and a line in each log that says whether the thing under test was used at all.
