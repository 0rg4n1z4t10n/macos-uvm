# 13. Working with few Macs

The whole project ran on GitHub's free machines, without an Intel Mac at hand. This chapter is about how.

## The bottleneck

GitHub gives a public project up to five Macs at a time. In the first day our jobs **waited 48 hours in total for 52 hours of work**, and 43 of those hours passed while fewer than five of ours ran. So the supply of Intel Macs was the limit, not our share. Between 23 and 25 December the project started 2,268 workflow runs ([data/runs.tsv](../data/runs.tsv)) and logged some 3,000 timed VM starts ([data/rows.tsv](../data/rows.tsv)).

## Live sessions

A job that starts one VM and ends wastes a Mac that took minutes to get. So a session keeps a Mac for up to five hours and looks for new numbered scripts on its branch, runs them and pushes the log after each. The logs are the branches named `vmm-logs/…`. That is where the figures in this history come from.

Its trap: a session doesn't rebuild the VMM by itself. A dozen scripts in a row once ran an old build.

## Macs that fall silent

Some Macs stopped answering in the middle of a script, and GitHub noticed after 44 minutes.

| Suspect | What cleared it |
|---|---|
| Memory running out | Losses with 1.3 to 4.4 GB free |
| `vmnet`, the network | Losses without it |
| `hdiutil` | Lost all the same after we stopped using it |
| Our VMM | A program of 300 lines that only creates a VM's processors silenced a Mac in about 30 s (run 51544570957) |
| macOS 26 instead of 15 | The same there |
| Something else running on the Mac | Lists of all programs, once a second, show one busy VM and nothing else before a loss (26 December) |

- **What it follows is VM starts.** For two days we wrote "about one lost Mac in 13 starts", as if each start had the same small risk. That average was right and hid the pattern. On 26 December the sessions' logs were counted start by start, for 152 Macs with 2,065 VMs, of which 120 were lost: a Mac wears out.

| VMs that had answered on that Mac | Risk that the next one silences it |
|---|---|
| 0 to 9 | 1.5 % |
| 10 to 13 | 3 % |
| 14 to 16 | 12 % |
| 17 to 19 | 39 % |
| 20 to 26 | 45 % |

- **What makes no difference:** time (3 minutes or an hour), the VMs' memory and work, macOS 15 or 26, and how a VM ends, killed or switched off. The best Mac answered 26 times.
- **The likely cause, not proven:** GitHub's Macs are VMs themselves, run by a product called Anka, and each processor that a VM gets seems to use up something there that isn't given back. The Lima project measured something like it without our code: two VMs at once lost 15 of 24 machines, one VM none of 7. The count is in [silent-macs.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/host-base-i8co8m/docs/silent-macs.md).
- **Rules since then:** one VM at a time, and the old one's process has to end first. Since 26 December also at most 12 VMs on one Mac, those of image builds and failed starts included, then a new Mac. Our test sessions count and move on by themselves. The release check came to 15 VMs, and on macOS 26 to 27 with a trial after it, which is where two Macs had fallen silent. It was rewritten for 10 with the same checks, by asking more of each VM.
- **The lesson:** count what every loss has behind it, not only what it was doing last. The numbers had been in our logs since the first day.
- The cause inside Apple's or Anka's software is unknown. It says nothing about real Macs.

**What we built around it:**

- Results are saved after each start, the important ones first.
- A desk, one job on Linux, watches all sessions. When one is silent for 120 s, it ends it and starts it again, and the new Mac goes on with the same script.
- The desk also keeps the line: which stream gets the next Mac, in the owner's order.

## Linux first

At 03:58 on 24 December the owner asked whether Linux machines could speed things up. GitHub gives far more of those. Where we ended:

| Moved to Linux | How long |
|---|---|
| Building and checking the scripts, the guest's programs and the VMM before a Mac is asked for | under 30 s |
| Our VMM itself, with KVM: 200 of 200 starts of a test kernel, about 35 faults in its devices fixed by the morning of 24 December, four more under load a day later | about 10 min a change |
| Our own kernel | [chapter 3](03-own-kernel.md) |
| Loading Apple's kernels of all versions into memory and checking every driver's place, without running them | minutes |
| The test app for the owner's Mac | 20 s |
| The whole package, all but the Swift programs | 81 s |

**What must stay on a Mac:** anything that runs Apple's code. The licence of macOS allows VMs only on Apple's hardware, so Linux machines never run it. Our own build of the public kernel is another matter.

**The Swift programs** were the last part. The first ones built on Linux stopped at their first use of a type: the linker had left out parts that the Swift runtime looks for by name (inferred). With another linker `uvm` starts on a Mac; what stopped it next is in [chapter 6](06-images-and-registry.md#the-package-built-on-linux).

**Found only on Linux:** timers that came late, memory not lined up, a crash in Apple's published kernel source.

## Ten streams side by side

From 24 December 01:34 the work was split into streams with a branch each: VMM, firmware, kernel, first process, Apple silicon, Xcode, tools, runners and more. What that taught:

- **It hits limits.** Everything stood still from 04:23 to 06:32 and from 11:11 to 11:32 UTC that day, and from 05:53 to 21:01 on 26 December, when the account's allowance was used up.
- **Changes to shared code go through one stream.** The others hand over patches.
- **A figure isn't true because a report says so.** The later rule was to read the log again before telling the owner. Several "gains" ended there.
- **Write no machine's identity into a log.** Each session's log began with a line about its Mac, serial number and addresses included, and the logs are public. Found and stopped on 26 December.
- **Test on turns.** Two settings are only compared on the same Mac, one start each in turns, because Macs differ by a factor of two and slow down during a session.

## Twelve starts for each Mac

GitHub's Macs wear out by VM starts: 120 of 152 fell silent, most at the 15th to 20th. Since the evening of 26 December every session counts its starts and stops at twelve. What wears them out is something that each new virtual processor uses up: one VM whose four processors were kept got through 200 rounds on one Mac ([note](../notes/host-files-03-silent-macs.md)).

## A Mac that isn't GitHub's

From 27 December on GitHub's Macs had hardly a part any more. They can't start the Apple silicon VMs, and the owner's M5 Max can. For two days it worked through experiments in sessions that the owner opens ([chapter 15](15-app-start.md#a-lab-on-the-owners-mac)), while Linux machines read Apple's kernels and disks beforehand, so that a Mac's minute went to a start and not to a search. What that taught:

- **Limits end sessions too.** Several ended by our own rules for memory and disk. The app counted each copy of a disk in full, our scripts as nothing; since 0.0.47 it asks macOS where each piece of a file lies and counts each place once.
- **A test Mac is somebody's Mac.** One of our programs crashed at night, and macOS showed its report on the owner's screen.

Source: [what-runs-where.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-jbhtcc/docs/what-runs-where.md), [pkg-on-linux.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-jbhtcc/docs/pkg-on-linux.md).
