# What a copy weighs

28 December 2026. Experiments on Pedro's Mac may fill one folder up to a limit, and the app ends them when it's reached. It ended a session in the middle of the work. Our own scripts had counted 35 GB less than the app.

**Two ways to count.** On APFS a copy of a 17 GB disk image takes nothing until it's changed. The app counted each copy in full, and each name of a file with two names. The scripts used `du`, which counts such a file once. Both were wrong for the question that matters: how much room is gone?

**The first try at a fair count** went by a number that macOS gives a file and its copies in common. The test beside the disk's own free space showed the flaw: with the first change a copy gets a number of its own. A copy of 200 MB with 60 changed counted 400 MB, and the disk said 262. Our copies are nearly always changed ones, since VMs write to them.

**The second** asks macOS where each piece of a file lies on the disk, and counts each place once, however many files use it.

Two things came with it. Above 90 % of the limit the app now ends the programs but leaves the session open, because deleting needs a way in. And the scripts keep a list of what may be deleted, with why it's there and what brings it back. Past a line of its own, what was used longest ago goes first.
