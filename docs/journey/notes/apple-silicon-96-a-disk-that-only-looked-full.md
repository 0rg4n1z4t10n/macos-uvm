# A disk that only looked full (30 December 2026)

The first long run of the automatic tests on a real Mac went through 50 versions, then left out 187 parts: "37 GB are free, it needs 10 for a while and 35 stay free".

**What we thought first:** the app leaves something behind with every version. The versions' folders say no: those that the run brought were gone.

**What the results showed:** all 143 lines of one kind say 37 GB, and the load that stands beside each hardly moves, so they were written within a minute. The next part, Intel, saw 34 GB, and those after it 40. Nothing ran meanwhile. APFS gives the blocks of deleted files back in the background. The test had looked at the disk right after it deleted a version of several GB, found it full, went on to the next version, looked again, and so on through the whole list.

**The second fault made it worse:** "no room" ended a version like "passed" does, so Go On took all 187 for done.

**Now:** after a deletion the test waits up to five minutes for its room. A version without room is tried once more at the end of the run, and Go On takes it up as well. The results say how much was free all along, so that the next such number doesn't have to be guessed at.

**Found on the way, really left behind:** Rosetta's disk of a remote session (11 GB), which nothing deleted, and the version at which a run was stopped, when the next one started anew. Both go now.

**How sure:** the cause is read from the results. That the wait is long enough isn't known before the next run.
