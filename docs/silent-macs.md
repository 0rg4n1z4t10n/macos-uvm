# Why GitHub's Macs go silent

26 December 2026, from logs only; no Mac was used for this. The first list, with 32 cases, is in [`what-runs-where.md`](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-jbhtcc/docs/what-runs-where.md) of the Linux runners
stream. This adds the sessions since then. [`vmm/hosts/losses.py`](../vmm/hosts/losses.py) counts, [`silent-macs.tsv`](silent-macs.tsv) has a line for each Mac.

## In short

- **Known:** a Mac wears out by VM starts. Most go silent at the 15th to 20th, whether that takes 4 minutes or an hour. One answered 26, no other more than 23.
- **Likely, not proven:** each virtual processor that is made uses up something in Anka, the hypervisor in which GitHub's Macs run, and it isn't given back. Our VMs have four each.
- **Until that is settled:** at most 12 VM starts on one Mac, then a new one, and nothing after the 10th that can't be lost.

## What the logs show

152 Macs with 2,065 VM starts are counted one by one, 23 to 26 December. 120 were lost.

| Starts that had answered | Macs that got there | Lost before the next answer | For each start |
|---|---|---|---|
| 0 to 9 | 152 to 120 | 18 | 1.5 % |
| 10 to 13 | 115 to 99 | 12 | 3 % |
| 14 to 16 | 97 to 85 | 32 | 12 % |
| 17 to 19 | 61 to 24 | 48 | 39 % |
| 20 to 26 | 10 to 1 | 10 | 45 % |

If each start had the same risk, as we thought on 24 December (1 in 13), the last column would stay level. It rises thirty-fold. The kernel stream's 53 Macs, which kept other logs and were counted afterwards, show the same: 38 of them lost after 12 or more, the middle at 17 too.

The counts are a little low: starts that never answered are missing, and so are the VMs of `uvm build`. That explains part of the early losses, such as three of this stream's. A Mac whose last log was cut off counts as lost; a few may have been ended by hand.

### What doesn't matter

| Suspect | Why not |
|---|---|
| Time | the last start came 3 to 73 minutes after the session's; more minutes don't go with fewer starts (correlation -0.27) |
| Size and work of the VMs | the Xcode sessions ran VMs with 6 to 9 GB for up to four hours on one Mac. They start few, and lost few |
| The Mac's memory | 29 MB to 4.4 GB free at the end, no compression. What the Mac's own kernel keeps doesn't grow: 1,746 MB after 3 starts, 1,737 after 13 (`007.log` on 51532098847-hosts) |
| New memory for each VM | with `uvm-mem`, which hands the same memory from VM to VM, Macs were lost after 17, 16 and 16 VMs as well |
| How a VM ends | killed outright (`kill -9`) in the KVM stream's run 51904901874: 16, 19, 16, 17, 16 and 18 starts. Switched off by `SIGQUIT` elsewhere: the middle is 17. See below |
| macOS 15 or 26 | the middle is 17 on both |
| `hdiutil`, Spotlight, network, disks | losses without each of them (`host-files-01`, the first list) |
| A slow decline | the last start before a loss is as fast as the others on that Mac |
| Our VMM | `hvstress`, 300 lines without it, silenced a Mac in 20 s |

**`kill -9` isn't it.** The KVM stream counted 29 scripts with `SIGQUIT` that reached twenty starts on one Mac, and none of six with `kill -9` ([`kvm-03`](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-41damb/docs/journey/notes/kvm-03-after-a-kill.md)).
Those are ROW lines, and 24 of the 29 scripts print the rows of their Mac a second time at their end. By different starts five reach twenty, and one of them is such a second list too. Counted that way 16 to 19 is what `SIGQUIT` gets as well.

### What points at virtual processors

- 200 VMs without a processor, and 200 with 1 GB mapped, did no harm (`201.log` on 51544570957-hosts). The Mac went silent in the next step, which makes one processor for each VM, after at least 100 of them, or in the step after.
- Bare VMs with four processors, no macOS, 2 s each: silent after 25, which is 100 processors (51541257523-hosts, from the first list).
- macOS VMs with four: the middle is 17, which is 68. The highest are 23 and 26, which is 92 and 104.
- 51689845087-kboot is the only Mac with a mix: 17 VMs with four, then two with one, silent at the next (`100.log`).

So it isn't a plain limit on processors. Where it happens is a guess: nothing inside the Mac fills up, which leaves
Anka or the machine below it, and we can see neither. The test below shows that it takes new processors, not only running ones.

### What it doesn't explain

- `hvbench mem` and `hvbench par` silenced a Mac at once, five times, also as the first VM of a session. They write to new memory in a tight loop. That stays a rule of its own: never run them there.
- Mappings of 2 MB lost every Mac they were tried on, within one or two starts.
- 28 of the 120 losses came after 12 starts or fewer. Some are VMs we didn't count. For the others there may be a second cause, at about 1 in 100 starts.
- 51899120584, silent after 80 minutes: its log is gone with the Mac. The job builds two images and tests each in at least ten VMs, so it would have passed 17 in its second half.

## The limit to use now

1. **At most 12 VM starts on one Mac**, those of `uvm build`, `uvm run` and failed ones included. 80 % of the Macs got that far, most losses come later.
2. **What matters most goes first.** Nothing after the 10th start that can't be lost.
3. **Then a new Mac.** Ending a session in time costs its successor about 4 minutes of setting up. A lost Mac costs that and some 5 minutes until it's noticed, with the work since the last log.
4. **Several commands in one VM** rather than a VM for each, where a test allows it.
5. A job that needs more than 12 starts is split over two Macs. The Linux runners stream counted 12 in a quick release check and 15 in a full one, and up to 27 where a trial of the package follows on the same macOS 26 Mac (`docs/journey`). The test of the two runner images probably has more than 20 (counted from its script).
   Sessions count their starts now and take a new Mac after 12 by themselves (`vmm/hosts/starts.py`, `vmm/ci/starts.sh`; tried on Linux only).
6. Fewer processors for each VM (`CPUS=2`) may stretch this. Not tried.

Had all 152 Macs stopped at 12, 22 to 28 would have been lost, not 120.

## The test: processors that are kept

`vmm/tools/hvkeep.c`, 26 December, one Mac with macOS 15.8.3 (`056.log` on 52010843493-hostbase): one VM with four processors, made once, then 200 rounds of a second each. No macOS in it.

| Rounds | What ran | Result |
|---|---|---|
| 1 to 10 | one processor, the other three waiting | right |
| 11 to 30, 51 to 100 | all four | right |
| 31 to 50, 101 to 200 | all four, as for a new guest: first state, new memory | right |

That is 770 runs of a processor, 1.25 million pages written, 2.2 million exits. The Mac answered to the end and for the minute after.
Bare VMs like these, with processors made anew each time, silenced one after 25. So making processors is what wears a Mac out, or something that goes with making a VM for them. Running them isn't. One Mac, so it could still be luck, but no other with four processors for each VM got past 26.

What follows for our VMM: [`kept-processors.md`](kept-processors.md), a design.
Two more parts were planned, VMs with one processor against VMs with four until the Mac is gone. They are left out: they wear out Macs on purpose, and the logs say enough.

## What helped

The [Lima project's measurement](https://github.com/lima-vm/lima/pull/5707) (read by the Linux runners stream) that two VMs at once lose the runner in 15 of 24 jobs. A web search for others with this symptom under Anka found nothing on 26 December.
