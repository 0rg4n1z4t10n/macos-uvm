# The list inside the list

2026-12-28, Apple silicon, macOS 11.7.11 in full

macOS 11 seals its system volume with a tool that reads Apple's list of every file: owner, times, sums. Our volume got to the end of the list and then failed over one file that Apple's list didn't know, `remap.xml`.

It was ours. The tool changes into the volume before it writes its helper file, so the relative name we had given it put that file into the very volume it was about to seal. An older copy of it, elsewhere, was then read in its place. For two hours the error looked like a fault in how our disk stores files with holes, because that was the last thing it named.

With a full path the tool runs through. The seal still isn't Apple's: all 1,896,287 sums of the contents are there, and the total differs. So what's left is something the sums of the contents don't cover, such as a time or a mark on a file.

What we took from it: when a tool complains about a file, first ask who made that file.
