# Data kept from the logs

GitHub deletes the logs of a run after 90 days, and the `vmm-logs/…` branches are only kept as long as somebody wants them. These two tables were taken on 25 December 2026, 21:35 UTC, and went on to 28 December, 19:50.

## rows.tsv

Every timed start of a VM that our test scripts wrote down on GitHub's Intel Macs: 3,345 lines, one for each start (and some headings), taken from the log branches. Starts on the owner's Mac aren't in it: their figures are in the notes and in `docs/apple-silicon/measured.md` on the Apple silicon branch.
Three columns: the log branch without `vmm-logs/`, the file in it, and the line itself, with double spaces removed.

A line is `ROW name figures | details | settings`. The figures are seconds from the start of the VMM. Which ones they are changed with the scripts:

| Scripts | Figures |
|---|---|
| `trial.sh`, up to about 07:30 on 24 December | first output of the firmware, first line of the kernel, process 1, our init, shell on the serial line, first answer over vsock |
| `trial.sh` later (`fw kernel load1 ready cmd`) | first output of the firmware, kernel, process 1, agent ready, first command answered |
| `lib.sh` of `vmm/hostbase` with two figures | agent ready, first command answered |
| the same with three figures | agent ready, first command answered, and the same from the start of the VMM instead of the start script |

`-` means that the point wasn't reached or the log says nothing about it, for instance because kernel messages were off the serial line.
Two starts can only be compared when they come from the same file, better still when they took turns.

## runs.tsv

All 3,683 runs of this repository's workflows from 23 December 2026, 00:42 UTC on, with branch, commit, times, attempts, result and title. "cancelled" is mostly not a failure:
a waiting run was replaced by a newer push, or our own queue for Macs took it out and started it again later.
