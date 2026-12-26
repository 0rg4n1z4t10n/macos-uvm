# Why GitHub's Macs go silent

26 December 2026, from logs only; no Mac was used for this. The first list, with 32 cases, is in [`what-runs-where.md`](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-jbhtcc/docs/what-runs-where.md) of the Linux runners
stream. This adds the sessions since then. [`vmm/hosts/losses.py`](../vmm/hosts/losses.py) counts, [`silent-macs.tsv`](silent-macs.tsv) has a line for each Mac.

## In short

- **Known:** a Mac wears out by VM starts. Most go silent at the 15th to 20th, whether that takes 4 minutes or an hour. None has answered a 24th.
- **Likely, not proven:** each virtual processor that is made uses up something in Anka, the hypervisor in which GitHub's Macs run, and it isn't given back. Our VMs have four each.
- **Until that is settled:** at most 12 VM starts on one Mac, then a new one, and nothing after the 10th that can't be lost.

## What the logs show

99 Macs with 1,318 VM starts are counted one by one, 24 to 26 December. 72 were lost.

| Starts that had answered | Macs that got there | Lost before the next answer | For each start |
|---|---|---|---|
| 0 to 9 | 99 to 77 | 8 | 1 % |
| 10 to 13 | 74 to 61 | 8 | 3 % |
| 14 to 16 | 61 to 52 | 21 | 12 % |
| 17 to 19 | 38 to 19 | 27 | 33 % |
| 20 to 23 | 8 to 1 | 8 | 57 % |

If each start had the same risk, as we thought on 24 December (1 in 13), the last column would stay level. It rises fifty-fold.

The counts are a little low: starts that never answered are missing, and so are the VMs of `uvm build`. That explains part of the early losses, such as three of this stream's. A Mac whose last log was cut off counts as lost; a few may have been ended by hand.

### What doesn't matter

| Suspect | Why not |
|---|---|
| Time | the last start came 3 to 73 minutes after the session's; more minutes don't go with fewer starts (correlation -0.27) |
| Size and work of the VMs | the Xcode sessions ran VMs with 6 to 9 GB for up to four hours on one Mac. They start few, and lost few |
| The Mac's memory | 29 MB to 4.4 GB free at the end, no compression. What the Mac's own kernel keeps doesn't grow: 1,746 MB after 3 starts, 1,737 after 13 (`007.log` on 51532098847-hosts) |
| New memory for each VM | with `uvm-mem`, which hands the same memory from VM to VM, Macs were lost after 17, 16 and 16 VMs as well |
| How a VM ends | killed outright in the KVM stream's run 51904901874: 16, 19, 16, 17, 16 and 18 starts. Stopped in order elsewhere: the same |
| macOS 15 or 26 | the middle is 17 on both |
| `hdiutil`, Spotlight, network, disks | losses without each of them (`host-files-01`, the first list) |
| A slow decline | the last start before a loss is as fast as the others on that Mac |
| Our VMM | `hvstress`, 300 lines without it, silenced a Mac in 20 s |

### What points at virtual processors

- 200 VMs without a processor, and 200 with 1 GB mapped, did no harm (`201.log` on 51544570957-hosts). The Mac went silent in the next step, which makes one processor for each VM, after at least 100 of them, or in the step after.
- Bare VMs with four processors, no macOS, 2 s each: silent after 25, which is 100 processors (51541257523-hosts, from the first list).
- macOS VMs with four: the middle is 17, which is 68, and none beyond 23, which is 92.
- 51689845087-kboot is the only Mac with a mix: 17 VMs with four, then two with one, silent at the next (`100.log`).

So it isn't a plain limit on processors. A processor that runs for long, and moves between the Mac's own four, may use up more than one that is gone after 3 ms. That is a guess. So is where it happens: nothing inside the Mac fills up, which leaves
Anka or the machine below it, and we can see neither.

### What it doesn't explain

- `hvbench mem` and `hvbench par` silenced a Mac at once, five times, also as the first VM of a session. They write to new memory in a tight loop. That stays a rule of its own: never run them there.
- Mappings of 2 MB lost every Mac they were tried on, within one or two starts.
- 16 of the 72 losses came after 12 starts or fewer. Some are VMs we didn't count. For the others there may be a second cause, at about 1 in 100 starts.
- 51899120584, silent after 80 minutes: its log is gone with the Mac. The job builds two images and tests each in at least ten VMs, so it would have passed 17 in its second half.

## The limit to use now

1. **At most 12 VM starts on one Mac**, those of `uvm build`, `uvm run` and failed ones included. 81 % of the Macs got that far, most losses come later.
2. **What matters most goes first.** Nothing after the 10th start that can't be lost.
3. **Then a new Mac.** Ending a session in time costs its successor about 4 minutes of setting up. A lost Mac costs that and some 5 minutes until it's noticed, with the work since the last log.
4. **Several commands in one VM** rather than a VM for each, where a test allows it.
5. A job that needs more than 12 starts is split over two Macs. A release check has 11 to 14 today. The test of the two runner images probably has more than 20 (counted from its script).
6. Fewer processors for each VM (`CPUS=2`) may stretch this. Not tried.

Had all 99 Macs stopped at 12, 12 to 16 would have been lost, not 72.

## A test that would settle it

One session, no macOS in the VMs, `hvstress` with a line pushed at least once a second. Each part goes on until its count is reached or the Mac is gone; the desk then goes on with the next part on a new Mac. At most three Macs, about 3 minutes with VMs on each.

| Part | What it does | What it tells |
|---|---|---|
| 1 | VMs with one processor that runs for 1 s, up to 120 | Lost near 17: it's the number of VMs. Near 70 to 100, or not at all: it's processors, and `CPUS=2` helps |
| 2 | one VM with four processors, kept; they run and stop 120 times and aren't made anew | Survives: the VMM could keep its process and processors, and start the next guest in them |
| 3 | VMs with four processors that run for 1 s, up to 40 | The yardstick: should be lost near 17 to 25 |

If part 2 survives, sessions could do far more on each Mac. Users of GitHub's Macs gain little: a job there starts one or two VMs.

## What helped

The [Lima project's measurement](https://github.com/lima-vm/lima/pull/5707) (read by the Linux runners stream) that two VMs at once lose the runner in 15 of 24 jobs. A web search for others with this symptom under Anka found nothing on 26 December.
