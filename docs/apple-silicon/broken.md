# Broken on this branch

What a change of ours broke or what we know to be wrong, until it's fixed. Nothing on this list may reach `master` with the change that brings it.

| What | Since | How seen |
|---|---|---|
| 27.3.1 in full: the Apple logo stays 14 to 22 s in about one of four starts | first full start, 28 December 2026 | the card's picture log. The login window waits for the window server |
| 11.7.11's recovery: kernel panic "Spinlock timeout after 12584066 ticks" (0.52 s) with 4 processors and heavy disk work, 3 of about 12 runs. A processor that holds a lock stands still for longer than half a second: most likely it waits inside our program for the Mac's disk. The boot argument `slto_us` didn't move the limit | 28 December 2026 | the VM's last words. With 1 processor no lock is waited for |
| 11.7.11 in full: the sealed system volume's total isn't Apple's (all sums of the contents are), so it doesn't start as a full system yet | 28 December 2026 | Apple's sealing tool ends with status 65 and prints another root hash |
| Recovery as a whole, from its own first program: ends at Apple's page "Activate Mac" (27.3.1 and 11.7.11), because the VM has nothing to make the request from. Not worked round. Its apps start one by one | 28 December 2026 | picture of 27.3.1, log of 11.7.11 |
