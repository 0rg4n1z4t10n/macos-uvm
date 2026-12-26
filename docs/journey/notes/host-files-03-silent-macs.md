# Notes from the host files stream: silent Macs, counted

26 December, from 21:10 UTC. Logs only. All of it is in [`docs/silent-macs.md`](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/host-base-i8co8m/docs/silent-macs.md).

- **Two days of wrong suspects:** `hdiutil`, vmnet, free memory, Spotlight, macOS 15, two VMs at once. Each had a loss or two that fitted, and later one that didn't.
- **"About 1 in 13 starts" hid the pattern.** That average from 24 December was right, and misleading: it sounds like chance. Five Macs lost after 16 to 19 starts each in one run made a chance unlikely. Counted start by start for 152 Macs,
  the risk is 1.5 % for each of the first nine starts and nearly half from the 20th on. A Mac wears out.
- **What wears out is still a guess:** virtual processors, inside the hypervisor that GitHub's Macs run in.
- **The lesson:** count what every loss has behind it, not only what it was doing last. The numbers were in the logs from the first day.
- **A trap in our own logs:** many scripts print all their results again at the end. Counted as lines, 29 scripts got past twenty starts. Counted as starts, five did.
