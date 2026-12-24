# What each piece of the fast boot is worth

Two measurements of the finished set, because the pieces' savings overlap:

1. **Turned off one at a time.** The finished set without one piece, against the finished set on the same Mac. What we would lose without it today.
2. **Added one by one**, from recovery as it was to the finished set, in the order they came. What it gave on top of the pieces before it.

Why each piece is there is in [`docs/boot-decisions.md`](../../docs/boot-decisions.md); the entry numbers are the same. `bench.py pieces` lists the pieces and their settings.

It hasn't run on a Mac; the whole workflow ran on Linux with stand-ins (run 51608015294). It's meant for the end of the boot work, as it takes 54 Macs in turn, roughly 10 to 20 minutes each.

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
  Pieces that need another image are compared on APFS, as the HFS+ disk always has the unpacked cache, the smaller signature and the process 1 without libraries.
- Added: four neighbouring steps there and back (A B C D C B A), so that a Mac that slows down counts for neither. The next block begins with the last step of this one.
- Two times, from the VMM's start: to the answer to `/usr/bin/true` over vsock, and to the first answer from github.com, looked up by name right after that command. The time of the
  first name found is noted as well. Each start gets a fresh copy of its image, read once so that it's in the Mac's memory.
  On the firmware path the time starts after OpenCore's disk has been made.
- `hostbench` measures the Mac before and after the starts.
- The time after each step is worked out from the finished set's time back, by how many times faster each step made the same Mac. Adding up seconds from Macs of different speed would be off by seconds.
- The table gives the middle value and its range (90 of 100 re-drawn samples). "Not clear" means that the range includes 0.

## What it leaves out

- The early start of the serial shell (entry 3): it starts nothing that answers over vsock.
- The machine ID with the settings store (13): without them the kernel doesn't start.
- The disk that says it is an SSD (16) is only among the steps, as the finished set's disk is on virtio.

The last page records after 5 s (29) aren't in the finished set. They're added to it in the same rounds and have a table of their own.

## When the finished set changes

Open, and not in the set: the kernel branch's switches (`docs/boot-decisions.md`, entry 36). They would go into `TRY`, or into `FINISHED` and `ADD` once chosen.

Change `FINISHED`, `ADD` and `OFF_SETTINGS`, `OFF_IMAGES` or `TRY` in `bench.py`. `test.sh` checks on Linux, in under a minute, that the last step is the finished set, that `direct-boot.sh`'s defaults are in it, that the
scripts or the VMM read each setting, and that the entries exist in the record. It then runs `run.sh` with the real `direct-boot.sh` around a stand-in for the VMM (`standin/`), including a Mac lost
half-way. The linux-checks workflow runs it on every push.
