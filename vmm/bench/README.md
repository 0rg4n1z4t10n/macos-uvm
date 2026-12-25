# What each piece of the fast boot is worth

Two measurements of the finished set, because the pieces' savings overlap:

1. **Turned off one at a time.** The finished set without one piece, against the finished set on the same Mac. What we would lose without it today.
2. **Added one by one**, from recovery as it was to the finished set, in the order they came. What it gave on top of the pieces before it.

Why each piece is there is in [`docs/boot-decisions.md`](../../docs/boot-decisions.md); the entry numbers are the same. `bench.py pieces` lists the pieces and their settings.

It hasn't run on a Mac; the whole workflow ran on Linux with stand-ins (run 51608015294). It's meant for the end of the boot work, as it takes 90 Macs in turn, roughly 10 to 20 minutes each.

## Run it

Push a file `vmm/bench/start`:

```
set=final        # a name; results under another name don't count
rounds=6         # boots of each piece turned off
repeats=3        # Macs for each step added
parallel=2       # Macs at a time
```

With `where=ubuntu-latest` as well, the same workflow runs with stand-ins on Linux, to try it out.

`boot-bench.yml` then plans the blocks, runs them and writes the table to the run's summary and to the branch `vmm-logs/<run>-<set>-table`. Each start's line is pushed at once
to `vmm-logs/<run>-<set>-<block>-bench`. A block counts when all of it ran on one Mac. After a lost Mac the next of three passes runs the block again; if some are still missing
then, run the workflow again or change `parallel` and push: finished blocks aren't repeated.

## How it measures

- One block is one Mac with at most eight starts, one VM at a time. The first start is a warm-up and doesn't count.
- Turned off: the finished set runs before and after the five pieces, and each piece is compared with the line between the two. The pieces change places from round to round.
  The APFS disk loads libnetwork at the first lookup, so the web answer without HFS+ (30) holds entry 38 as well, and its cache has one signature, not two parts (47).
  The wait for the clock and the start's own code (both 46) are turned off together, as either alone hides behind the other.
  The smaller signature (11) is measured there against Apple's, so it holds entry 43's hashes too; those are also turned off by themselves.
  Pieces that need another image are compared on APFS, as the HFS+ disk always has the unpacked cache, the smaller signature and the process 1 without libraries.
- Added: four neighbouring steps there and back (A B C D C B A), so that a Mac that slows down counts for neither. The next block begins with the last step of this one.
- Two times: to the answer to `/usr/bin/true` over vsock, sent by the program that waits for the VM, and to the first answer from github.com, looked up by name right after that command. The time of the
  first name found is noted as well. Each start gets a fresh copy of its image, read once so that it's in the Mac's memory.
  The time starts with the command that starts the VM (`direct-boot.sh`), and on the firmware path with the VMM, after OpenCore's disk has been made. So the direct boot carries 0.1 to 0.2 s of script that the
  firmware path doesn't.
- Before each start the Mac touches 256 MB. If that takes ten times as long as at first, the block stops and runs again on another Mac.
- `hostbench` measures the Mac before and after the starts.
- The time after each step is worked out from the finished set's time back, by how many times faster each step made the same Mac. Adding up seconds from Macs of different speed would be off by seconds.
- The table gives the middle value and its range (90 of 100 re-drawn samples). "Not clear" means that the range includes 0.

## What it leaves out

- The early start of the serial shell (entry 3): it starts nothing that answers over vsock.
- The machine ID with the settings store (13): without them the kernel doesn't start.
- The interrupt routes for more disks (41): they aren't for speed.
- The kernel kept ready for the next start (45): it's off, as two of GitHub's Macs were lost around its starts.
- Bash started by the agent itself (44): only shell commands gain, and the benchmark's first command is none.
- What the code signing driver's absence (48) is for: a developer's program that answers without Apple's launchd. The driver itself is among the pieces, but no difference is expected at the first command.
- The disk that says it is an SSD (16) is only among the steps, as the finished set's disk is on virtio.

`uvm-start` (39) isn't in the finished set. It's put in `direct-boot.sh`'s place in the same rounds and has a table of its own.

## When the finished set changes

`WAITING` in `bench.py` holds what may become a step once it's a default. Nothing times these before the VMM here has them:

- Entry 49, library code without a hash yet ends no program. `UVM_VMM_KILL_UNSIGNED=1` turns it off, and commands then wait, so that pair shows what it saves.
- Entry 50, guest memory from the Mac's 2 MB pages. A Mac runs out of them as it's used, so its block has to start `uvm-mem` before anything else and its share depends on the Mac's age.
- Entry 51, two small cuts in the kernel's start. The third, the kernel's first time from the VMM, does nothing in Apple's kernel.

Open, and not in the set: what entry 36 of `docs/boot-decisions.md` doesn't mark as "now 42", and `mbuf_pool=64` of entry 46, which waits for a load test. They would go into `TRY`, or into `FINISHED` and `ADD` once chosen.

Change `FINISHED`, `ADD` and `OFF_SETTINGS`, `OFF_IMAGES` or `TRY` in `bench.py`. `test.sh` checks on Linux, in under a minute, that the last step is the finished set, that `direct-boot.sh`'s defaults are in it, that the
scripts or the VMM read each setting, and that the entries exist in the record. It then runs `run.sh` with the real `direct-boot.sh` around a stand-in for the VMM (`standin/`), including a Mac lost
half-way. The linux-checks workflow runs it on every push.
