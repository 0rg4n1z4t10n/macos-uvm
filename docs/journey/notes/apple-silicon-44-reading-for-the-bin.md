# Reading for the bin

27 December 2026, on Pedro's M5 Max with macOS 26.7.2, load 5 to 8 of 18 processors.

A start of macOS reads thousands of small pieces from its disk, one after the other. Since a few days a small program of ours asks for all of them early, from a list that the first start leaves behind. That saved a good part of a second, and we thought of it as the program that uses idle processors.

Then we looked at what each of the four processors does, 2,170 times a second. Between 0.1 and 0.34 seconds after the click none of them is idle. And the busiest program of all was ours, the one for idle processors.

**The first idea made it worse.** The list names every page that's in memory, also those that the kernel had read along and nobody ever used. macOS can tell the used ones apart. That made the list a third shorter, and each start 13 to 24 ms longer. Some pages count as unused and are needed all the same.

**The second was one line.** Our program read 400 MB into its own memory and threw them away. Only the copy that the kernel keeps on the way was of any use. macOS has a call for exactly that: read this soon, but don't give it to me. Now nothing is copied, and Disk Utility opens 25 ms sooner, Terminal on macOS 13.6 56 ms, Terminal on 27.3.1 10 and Web Browser 2. No app got slower.

It holds for every app and every version, and there's less of our code than before.
