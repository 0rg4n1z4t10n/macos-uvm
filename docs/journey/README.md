# The journey of macos-uvm

The history of this project from its first day, kept as the base for a write-up: what was tried, what happened, what was wrong, what fixed it and how that was shown.

- [timeline.md](timeline.md): one line for each milestone, with its time, source and figure
- [runs.md](runs.md): the runs that matter, with their key lines, because GitHub deletes run logs after a while
- Chapters: [chapters/](chapters/)
- [dead-ends.md](dead-ends.md): ways that led nowhere and guesses that were wrong, with what disproved them
- [open-questions.md](open-questions.md): what nobody has explained or checked yet
- [notes/](notes/): short notes that a work stream writes when it finds something new

How to read the figures:

| Mark | Meaning |
|---|---|
| **log** | read from a log; the log is named |
| **report** | reported by the work stream that ran it, not read again by somebody else |
| **M5 Max** | measured on the project owner's own Mac, an Apple M5 Max |
| **estimate** | worked out, not measured |

Times are UTC. "Quick", "ordinary" and "slow" Macs are GitHub's Intel runners, which are virtual machines themselves and differ by a factor of two and more.
A figure from one of them can only be compared with one from the same session. Where two sources disagree, both are given.

Several work streams ran side by side, each on its own branch. A branch named only by its last part, like `zzi2w0`, is `claude/project-thread-zzi2w0` or `claude/…-zzi2w0`.
Logs are in branches named `vmm-logs/<run>-<name>`.
