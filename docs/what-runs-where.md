# What runs where, and why

Measured from every GitHub Actions run of this repository between 2026-12-23 00:50Z and 2026-12-24 04:02Z: 211 Mac jobs, 52 hours of Mac time.

## The rule

- **Mac:** anything that boots macOS or measures time on Hypervisor.framework. Apple's licence (section 2J) keeps macOS on Apple computers.
- **Linux:** everything else. No Apple kernel, kext, recovery file or SDK goes on a Linux runner. Our own build of Apple's published kernel source may.

| Work | Where |
|---|---|
| Syntax, missing files, C compiled for macOS (`vmm/ci/check.sh`) | Linux, before any Mac job of `vmm.yml` |
| Firmware, OpenCore, edk2 variants | Linux |
| Portable Swift core, registry round trip, Go runner | Linux |
| uvm-vmm's devices, our own kernel | Linux with KVM (separate work, in progress) |
| Swift app, PKG, signing | Mac |
| Booting macOS, boot times, Xcode | Mac |

## Where Mac time goes

| | Hours |
|---|---|
| Live sessions (one Mac runs scripts as they are pushed) | 15 |
| One-shot boots of uvm-vmm, QEMU and Virtualization.framework | 14 |
| macOS version tests | 18 |
| CI and releases | 4 |

- **Waiting costs as much as working.** Mac jobs waited 48 hours in total for a runner (median 8 minutes, one in ten over 34). 43 of those hours passed while fewer than five of our Macs were running, so the shortage is GitHub's supply of `macos-15-intel`, not our limit of five.
- **Live sessions sit idle.** In the seven sessions with a complete record, scripts ran for 203 of 295 minutes.
- **Building uvm-vmm is cheap:** 25 to 60 seconds a session. A binary linked on Linux works in principle (`KEEP=DIR vmm/ci/check.sh vmm/hv/Makefile`), but it comes from another compiler than the one we ship, so timings should not use it.

## Checks before a Mac job

    vmm/ci/check.sh                     # everything, about 3 s after the first run
    vmm/ci/check.sh vmm/live/140.sh     # one script, under 1 s: before each push to a live session
    vmm/ci/check.sh -C DIR              # another checkout

`.github/workflows/linux-checks.yml` runs it on every push (27 s) and other workflows can call it: add a job with `uses: ./.github/workflows/linux-checks.yml` and name it in the Mac job's `needs`. `[no check]` in the commit message gets a push past a wrong finding. A push with `[skip ci]` isn't checked on GitHub, so run the script first.

Replayed over the history, it finds the compile errors behind two failed live scripts and a missing folder that spoiled timed boots in four sessions. It can't find what only shows when a guest runs.

## To do when the paused streams resume

The Xcode, uvm and runner-in-VM streams are on hold until 2026-12-24 15:00 UTC. For them:

- **`recovery-xcode.yml`, `runner-recovery.yml`:** add the check job above and name it in the Mac job's `needs`. Both have their own `live.sh`; take the guard from commit 20ce624 so a script with a syntax error is reported, not run.
- **uvm (`claude/project-thread-nnsngh`):** `vmm/ci/trial.sh` line 13 needs `mkdir -p "$VMDIR"` (commit 5cc8abb).
