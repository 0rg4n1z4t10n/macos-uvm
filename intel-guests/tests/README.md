# Tests of Intel macOS that need nobody

`./tests.sh VERSION[-BUILD] recovery|full RESULTS_DIR` starts an Intel macOS 10.7 to 10.15 in our VM on an Apple silicon Mac, opens each app that it brings, does a small job in some of them, ends it, and adds one line for each to `RESULTS_DIR/results.jsonl`. Only what failed or was unsteady leaves a log and a picture. It exits with 0 if all passed, 1 if something failed, 2 if it couldn't begin; a line then says why. SIGTERM ends it cleanly within 20 s.

| Variable | Default | |
|---|---|---|
| `UVM_TESTS_CACHE` | `tests-cache` here | everything that comes from Apple or is made; nothing is written outside it and the results |
| `UVM_TESTS_KEEP_GB` | 16 | what stays free on the disk. Besides that a recovery takes 6 GB for a while, all of 10.7 to 10.12 25 GB, of 10.13 to 10.15 36 GB |
| `UVM_TESTS_KEEP` | | 1 leaves the disks that were made, for the next run |
| `UVM_TESTS_ONLY` | all | names of apps, with a `\|` between them |
| `KEYS` | `~/smc-keys` | the file with the two values of an Intel Mac's SMC; without them these versions show no window |
| `VMM` | `./uvm-vmm-core` | another VMM in this folder |

A line has `version`, `build`, `arch`, `system`, `test` (`start`, `screen`, `app`, `job`, `shutdown`), `name`, `path`, `result` (`passed`, `failed`, `unsteady`: failed first and passed the second time, `needs`: something that a VM lacks), `verdicts` (what each try said), `ms`, `why`, `files` and `load`, the Mac's load at that time.

- `apps.c` is the part in the guest, `uvm-apps`: it finds the apps in the folders where the system has them, starts each as a recovery or a click in the Dock does, waits for a window that has something drawn in it, does the app's job from `jobs.txt`, presses Command-Q, and asks the window server whether the app still takes its events. It changes nothing in an app.
- `orders.sh` is what the guest runs, from a disk of its own that `tests.sh` makes for each start, so that a new test needs no new disk of a system.
- `watch` runs the VM, ends one that hangs, and keeps the picture of what failed. `collect` makes the lines.
- After a panic the next start goes on with the apps that are left; what failed is tried once more in the end.
- `update.sh` makes a release of which Apple has only an update: on a copy of an older system of its line, in the recovery of that one, with the recovery's own `installer`. The list says which (`from: updates`, with `base` and the updates' addresses). It takes 4 GB more. All of 10.14 and 10.15 lies on APFS as on a Mac: `install.sh` has Apple's own installer lay out and fill an empty disk, in the recovery of that release, and `system-out.sh` hands the kernel out of it, which our side can't read there. All of 10.7 to 10.13 lies on HFS+.
- `../releases-intel.json` lists the releases and where Apple has them.

What it doesn't show: whether what an app draws is right, only that it draws; and an app without a job in `jobs.txt` was only opened, looked at and ended.
