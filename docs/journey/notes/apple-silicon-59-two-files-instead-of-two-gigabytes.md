# Two small files instead of 1.8 GB

28 December 2026. Metal on Big Sur needs two libraries that recovery's library cache lacks. The first tries took the full system's cache instead, 2.4 GB for 0.2 MB. The owner asked whether one can't add libraries to a cache, and what the large one costs in time.

**Time: next to nothing.** Two disks of 11.3, alike but for the cache, ten starts each in turns: 0.96 s to Terminal's picture with recovery's, 0.99 with the full one. It's the size that hurts: 1.8 GB on the disk and about 0.3 GB more memory for cached files.

**Adding is possible, beside the cache rather than in it.** A program made on Linux takes both libraries out of the full cache and writes them as ordinary files, checked word by word against the cache.

**On the Mac both files loaded, and Metal crashed.** The address was in no library at all. The list of names in a library counts each name's place from the library's head. In a cache the data lies hundreds of megabytes behind the code, in a file right behind it, and the list had been copied as it was. Only the graphics bundle, which builds its classes on those of the second library, ever used such a name. The check on Linux had compared the list with the cache's and called it right because it was the same.

With each place written anew: 5 of 5 starts on 11.3, 5 of 5 on 11.2.3 and 4 of 4 on 11.0.1, with 0.4 MB of files.
