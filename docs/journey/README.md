# The journey of macos-uvm

In three days and a night, 23 to 26 December 2026, from an empty repository to macOS that starts from nothing and answers its first command in **1.8 s on a quick one of GitHub's Intel Macs**, 2 to 5 s on the others, and in **0.14 s on an M5 Max**, with images in a registry, versions from 10.8 to 26, developer tools, an iPhone simulator, a real GitHub Actions job, and Terminal, Calculator and a web browser in windows of the Mac.

The history of this project from its first day, kept as the base for a write-up: what was tried, what happened, what was wrong, what fixed it and how that was shown.

- [timeline.md](timeline.md): one line for each milestone, with its time, source and figure
- [runs.md](runs.md): the runs that matter, with their key lines, because GitHub deletes run logs after a while
- Chapters:
  1. [First boot: a VMM of our own, and firmware](chapters/01-first-boot.md)
  2. [Direct boot: the VMM starts Apple's kernel itself](chapters/02-direct-boot.md)
  3. [A kernel of our own](chapters/03-own-kernel.md)
  4. [Boot time, step by step](chapters/04-boot-time.md)
  5. [Recovery as the base, and layers on top](chapters/05-recovery-and-layers.md)
  6. [Images, the registry and the command line](chapters/06-images-and-registry.md)
  7. [A VM from the Mac's own files](chapters/07-from-host.md)
  8. [Every macOS from 10.8 to 26](chapters/08-older-macos.md)
  9. [Making applications work: tools, browsers, Xcode](chapters/09-tools-and-xcode.md)
  10. [A real GitHub Actions job in our VM](chapters/10-runners.md)
  11. [Apple silicon: 0.14 s, and windows](chapters/11-apple-silicon.md)
  12. [A shell in the VM on the owner's Mac](chapters/12-remote-session.md)
  13. [Working with few Macs](chapters/13-few-macs.md)
  14. [Safari in a window of the Mac](chapters/14-safari.md)
- [data/](data/): every timed VM start and every workflow run, as tables
- [pictures/](pictures/): the screenshots shown in the chapters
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
