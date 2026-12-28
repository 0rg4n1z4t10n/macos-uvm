# Notes from the host files stream: silent Macs, counted

26 December, from 21:10 UTC. From logs, then one short test. All of it is in [`docs/silent-macs.md`](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/host-base-i8co8m/docs/silent-macs.md).

- **Two days of wrong suspects:** `hdiutil`, vmnet, free memory, Spotlight, macOS 15, two VMs at once. Each had a loss or two that fitted, and later one that didn't.
- **"About 1 in 13 starts" hid the pattern.** That average from 24 December was right, and misleading: it sounds like chance. Five Macs lost after 16 to 19 starts each in one run made a chance unlikely. Counted start by start for 152 Macs,
  the risk is 1.5 % for each of the first nine starts and nearly half from the 20th on. A Mac wears out.
- **What wears out:** something that new virtual processors use up, inside the hypervisor that GitHub's Macs run in. One VM whose four processors were kept got through 200 rounds on one Mac (`vmm/tools/hvkeep.c`, 52010843493).
  VMs like it with new processors each time silenced one after 25. That led to a [design](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/host-base-i8co8m/docs/kept-processors.md) for starting guest after guest in one process.
- **Quiet isn't lost:** in that session the per-second signal stopped half a minute after the end, which looked like a loss. A `git push` had hung for 10 s three times over. The Mac was fine.
- **The lesson:** count what every loss has behind it, not only what it was doing last. The numbers were in the logs from the first day.
- **A trap in our own logs:** many scripts print all their results again at the end. Counted as lines, 29 scripts got past twenty starts. Counted as starts, five did.
- **Guest after guest in one process** works on Linux with KVM: 100 in a row, and none finds anything of the one before. The trick was to leave the VMM's sources alone: they are built once more as a library with its own `malloc`, `open`, `pthread_create` and the like, which keep count, and a fresh copy is loaded for each guest.
- **What only the search of our own memory found:** marks of the guest in KVM's shared page of each processor, and on the threads' stacks just below the function that was wiping them. The next guest could have seen neither.
- **Paused** at 22:20 UTC for start speed and Apple silicon, with one bug open: `SIGQUIT` during heavy writing ([`kept-processors.md`](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/host-base-i8co8m/docs/kept-processors.md)).
