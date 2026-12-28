# A list that costs nothing

27 December 2026, on Pedro's M5 Max with macOS 26.7.2, the VM with 27.3.1.

Every app that takes text asks macOS for the list of keyboards. Our samples said that this takes 25 ms of an app's start, and macOS has a file to keep that list in. In our VM the file is never there when an app starts. It looked like the best thing left to win, for all apps at once.

macOS does write it, we found, a moment after Terminal has opened. We kept the file and gave it to the next VM. It was thrown away and written anew. The reason took a while: macOS compares the dates of four folders, such as "Keyboard Layouts", with those in the file, and in our VM these folders are made new at each start. With the old dates the file was accepted.

And then nothing happened. Terminal took 1056 ms with the file and 1050 without, Disk Utility 744 and 758, in nine starts each, which is inside the usual spread. Web Browser may not even read the file, because its sandbox doesn't let it.

So the 25 ms were counted right and still weren't there to win. An app does several things at once, and what we had seen on one processor was done while another one was still busy with something that took longer. We knew that rule from note 39. We'll look at who waits for whom first, and at the amount of work second.
