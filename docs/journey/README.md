# The journey of macos-uvm

In eight days, 23 to 30 December 2026, from an empty repository to:

- **Intel Macs:** macOS that starts from nothing and answers its first command in **1.8 s on a quick one of GitHub's Macs**, 2 to 5 s on the others, with images in a registry, versions from 10.8 to 26, developer tools, an iPhone simulator and a real GitHub Actions job.
- **An M5 Max:** the first command after **0.10 to 0.15 s**, Terminal, Web Browser and Safari of the VM in windows of the Mac within **0.7 to 2 s of the click**, Apple's recovery systems from macOS 11.0.1 to 27.3.1, and all of macOS 11.7.11 to 27.3.1 with its desktop in 3 to 8 s. One app out of all of 27.3.1, without its desktop, within **2.3 to 3 s of the click**.
- **Intel macOS on that same Mac:** the recoveries of 10.7.5 to 10.15.8 with their windows, all of 10.7.5, 10.8.5 and 10.15.7 with the desktop, and a build with Apple's compiler **as quick as under Rosetta**.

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
  15. [From the click to the picture](chapters/15-app-start.md)
  16. [macOS 11 to 27 on Apple silicon, and a graphics card for 11](chapters/16-macos-11-to-27.md)
  17. [Intel macOS on an Apple silicon Mac](chapters/17-intel-on-apple-silicon.md)
  18. [All of macOS, from 27 down](chapters/18-full-macos.md)
  19. [Intel macOS, whole and as fast as Rosetta](chapters/19-intel-as-fast-as-rosetta.md)
  20. [One app out of all of macOS](chapters/20-one-app.md)
  21. [Faults that nobody sees: Rosetta, the graphics card's memory, m1n1](chapters/21-faults-that-nobody-sees.md)
  22. [Tests without anyone, and borrowed drivers](chapters/22-tests-without-anyone.md)
- [data/](data/): every timed VM start on GitHub's Macs and every workflow run, as tables, to 28 December
- [pictures/](pictures/): the screenshots shown in the chapters
- [dead-ends.md](dead-ends.md): ways that led nowhere and guesses that were wrong, with what disproved them
- [open-questions.md](open-questions.md): what nobody has explained or checked yet
- [notes/](notes/): short notes that a work stream writes when it finds something new

## How far the story goes

The work goes on while this is written. The chapters cover each branch up to this commit:

| Branch, `claude/…` | Commit | Time | What it holds |
|---|---|---|---|
| `apple-silicon-boot-wmwqgu` | `100941f1` | 30 Dec 03:26 | Apple silicon: starts, windows, app speed, all of macOS, tests |
| `project-thread-0yh58v` | `ae09870c` | 30 Dec 02:08 | Intel macOS on Apple silicon |
| `project-thread-yqp5jv` | `d6ad56da` | 29 Dec 21:42 | macOS versions, macOS 11's kernels and drivers, m1n1, the list of apps |
| `boot-test-picker-qzg96u` | `220b617e` | 29 Dec 07:42 | The window for every version |
| `project-thread-2fb9xf` | `6551659b` | 27 Dec 18:45 | VirtualMac1,1 |
| `master` | `70649662` | 28 Dec 03:49 | `uvm` itself, release 0.0.13 |
| `uvm-arm64-nnsngh` | `d35663d5` | 27 Dec 16:33 | `uvm` on Apple silicon |
| `host-base-i8co8m` | `181c0d78` | 26 Dec 22:41 | The Mac's own files, silent Macs |
| `own-kernel-e8u16e` | `c192c335` | 26 Dec 22:49 | Our own kernel, prepared kernels |
| `project-thread-apw05t` | `a2f59ad8` | 26 Dec 22:16 | Developer tools |

## How to read it

| Mark | Meaning |
|---|---|
| **log** | read from a log by whoever wrote the chapter; the log is named |
| **report** | reported by the work stream that ran it, not read again by somebody else. Nearly all figures from 27 December on are of this kind |
| **M5 Max** | measured on the project owner's own Mac, an Apple M5 Max |
| **estimate** | worked out, not measured |

Times are UTC. "Quick", "ordinary" and "slow" Macs are GitHub's Intel runners, which are virtual machines themselves and differ by a factor of two and more.
A figure from one of them can only be compared with one from the same session. Where two sources disagree, both are given.

Several work streams ran side by side, each on its own branch. A branch named only by its last part, like `zzi2w0`, is `claude/project-thread-zzi2w0` or `claude/…-zzi2w0`.
Logs are in branches named `vmm-logs/<run>-<name>`.
