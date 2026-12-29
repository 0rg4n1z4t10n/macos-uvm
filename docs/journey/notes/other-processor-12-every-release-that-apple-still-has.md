# Every release that Apple still has

2026-12-29, Intel macOS on Apple silicon

Pedro wants the tests to run every release from 10.7 on that we can find, from Apple's own servers only. There are 209 builds of 61 versions from 10.7 to 10.15, and Apple's list of whole installers has 13 of them.

Recovery systems were easier than they looked. From 10.13 on, each of Apple's updates brings the whole recovery system of its release, in a disk image inside a package inside a disk image. That made 68 more recoveries, at the price of downloading an update of 2 to 8 GB for half a gigabyte in it. It doesn't need to: the outer disk image says at its end which piece of the disk lies where in the file, so our tool gets that end first, then only the pieces with the recovery in them. 66 of the 68 came that way in 4 to 7 s each on GitHub's Linux machines, with the sums of the whole-download way; the other two had parentheses in a folder's name, which a script of ours didn't expect. An old update for recoveries alone, in the catalog of 10.9, turned out to hold the recovery of 10.9.0.

Then his idea: a recovery can install its whole system from Apple, so ask Apple as it does. All of them do ask the service that also gives us the recoveries of 10.7.5 to 10.12.6. For a recovery that service takes a made-up Mac. For the installation it answered 403 to each of nine made-up ones. The program in the recovery says why: what it sends is a sum over the numbers that are built into a real Mac. We have no such numbers of our own to send, and stopped there. From 10.13 on a recovery may also use the public list of installers, which we had read already.

The other way to a whole system is Apple's updates themselves, put on an older system of the same line that we have. They come as packages, and the recovery below them has Apple's own `installer`, so nothing of ours touches the files.

178 such updates are still on Apple's support pages. Read on Linux, they say what they make and which line they belong on. With the 18 whole systems that Apple has, 82 more builds can come from them, all of them builds of the last versions of 10.8 to 10.15, so 100 of 209. That's from reading alone: the first one still has to be installed in the VM. What stays out is each line's early versions, such as 10.9 to 10.9.5 and 10.12 to 10.12.5: Apple's combined updates for them are there, but they need the system before them, and Apple no longer has that. An installer of 10.9, 10.10, 10.11, 10.12, 10.13, 10.14 and 10.15 as they first came out would open nearly all of those.
