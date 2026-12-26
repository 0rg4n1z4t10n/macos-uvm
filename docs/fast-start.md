# Starting VMs and building images in seconds (saved-state approach, rejected)

> **Status:** The owner rejected restoring a saved machine state on 2026-12-23. The plan now is a minimal base image that
> cold boots fast: see [boot-time.md](boot-time.md). This page stays as reference for save/restore facts, the step
> cache and the push costs, which still apply.

Requirement (the owner, 2026-12-23): a VM must start within a few seconds, and an image build must take a few seconds
when the base image is already downloaded.

Short answer: both are reachable on one host after a one-time warm-up, by never cold-booting on the hot path. Every
run and every build step resumes a saved machine state instead of booting. Cold boot cannot be made fast.

## What the numbers say

| Operation | Time | Source |
|---|---|---|
| Cold boot of a macOS guest to a usable session | about 20 s with no other VM running, about 30 s with one | Tart users on Apple's forums; Apple's reply had no tips except save/restore |
| Host side before the guest kernel starts | 0.3-0.5 s for the VM service, pre-boot 2-3 s | Eclectic Light |
| `saveMachineStateTo` | 1.5 s for 1.25 GB of state (831 MB/s) | Apple forums, after tuning |
| `restoreMachineStateFrom` | 3.4 s for 1.28 GB of state (381 MB/s) | Apple forums, after tuning |
| Same, without tuning | 30-40 MB/s, so tens of seconds | Apple forums |
| APFS `clonefile` of a disk | metadata only; grows with the number of file extents, not size. To measure on real images | |
| Empty ASIF overlay on a shared base (macOS 27) | a new small file, effectively instant | WWDC26 session 224 |

The tuning that took save/restore from 30-40 MB/s to 381-831 MB/s: `NSAppSleepDisabled` in the app's Info.plist, a
`ProcessInfo` activity with `.userInitiated`, `.latencyCritical` and `.idleSystemSleepDisabled` around the calls, and
raising the disk I/O policy to `IOPOL_IMPORTANT` during them. `uvm` must do all three.

State size follows guest memory, so restore time follows it too. Whether it tracks configured memory or only touched
pages is the main thing to measure first: at 381 MB/s, 1.3 GB restores in about 3.4 s, but 8 GB would take about 21 s.

## Rules of save/restore that shape the design

From Apple's documentation, Tart's source and forum reports:

1. The VM must be paused to save, and stopped (fresh `VZVirtualMachine`) to restore. Restore leaves it paused; call
   `resume()`.
2. The configuration at restore must match the one at save. Known breakers: a different MAC address, different
   devices or mounts, different CPU or memory. `validateSaveRestoreSupport()` does not catch every mismatch.
3. Savable devices only. Tart's suspendable mode drops audio and the virtio entropy device, and uses only
   `VZMacKeyboardConfiguration` and `VZMacTrackpadConfiguration` (no USB keyboard or pointer). Needs a macOS 14 host;
   Parallels documents suspend for macOS 14 and later guests only.
4. A host OS update can make saved files unreadable, and a file saved by a newer OS can't be restored on an older one.
   A user also reported restores failing while the Mac's session was locked (the state appears to be protected through
   the keychain). Treat saved states as local, disposable caches tied to one host, one user and one OS build.
5. Saved states are therefore never pushed to a registry. Images in the registry hold disks only.
6. Tart keeps the saved state when it copies a VM, but drops it whenever it assigns a new MAC, so a Tart clone that
   needs its own MAC always cold-boots. This is the problem to solve for clones.

## Design: per-host snapshots with fixed slot MACs

A **snapshot** is a local pair of files: a disk clone frozen at the moment of save, and the saved machine state. It is
keyed by (image digest, slot, cpus, memory, display, device set, host OS build).

**Slots solve the MAC problem.** Only two macOS VMs can ever run on a host, so `uvm` defines two slots, each with a fixed
locally administered MAC. A snapshot is made per slot. Two VMs restored from the same image never share a MAC, because
they are always in different slots, and the same slot reuses its MAC only after the previous VM is gone. The runner
already thinks in two slots, so slot = runner slot. Interactive `uvm run` takes whichever slot is free.

**Warm-up (once per image, slot and size, off the hot path):** after `uvm pull` or `uvm build`, boot the image cold in
the background (20-30 s), wait for the agent to report ready (login session and network up), drop caches in the guest
(`purge`) to shrink the state, pause, save state, and clonefile the disk next to it. If a restore ever fails (OS update,
config change), delete the snapshot, cold-boot once, and save a new one.

**Hot path (`uvm run IMAGE`), target 2-5 s:**

1. Pick a free slot; fail with exit 75 if none.
2. `clonefile` the snapshot's disk and saved state into the instance directory (milliseconds).
3. Build the configuration exactly as at save time (slot MAC, same devices, one virtio-fs device with an empty share).
4. `restoreMachineStateFrom` with the tuning above, then `resume()` (about 1.5-3.5 s for 1.2-1.3 GB of state).
5. Connect to the agent over vsock; it is already running, so it answers at once.
6. Resume hook in the agent, all in well under a second:
   - set the clock from the host (the guest clock is frozen at save time);
   - write fresh host random bytes into `/dev/random`, because every restore of a snapshot starts with the same RNG
     state;
   - set a per-instance hostname if asked;
   - mount the requested volumes.
7. Run the command or hand back the shell.

**Volumes after restore:** devices can't be added after a restore, but `VZVirtioFileSystemDevice.share` can be changed
while the VM runs. Snapshots therefore carry one virtio-fs device with a fixed tag and an empty
`VZMultipleDirectoryShare`; after resume, `uvm` sets the share to the directories requested with `-v`, and the agent
mounts them. This needs testing on a real host.

**What a snapshot shares between runs:** everything in the guest at save time, the same as a cloned disk already
shares: SSH host keys, caches, the machine identifier. Anything per-run must be injected after resume: the runner's
JIT config, secrets, hostname. Runner identity is therefore not a problem, because registration only happens after
resume.

## Two risks checked against sources

**Restore with a different disk path: very likely fine, still to test.** Apple documents restore failures only for an
unreadable file, a configuration whose content is incompatible with the saved state, or a VM that isn't stopped. The
known incompatibilities are device-level (MAC, devices, mounts, CPU, memory). Tart relies on a moved disk path working:
`tart clone` copies `state.vzvmsave` into the new VM's own directory and deliberately keeps the MAC when the source is
suspended (`generateMAC` is false for suspended sources), so the clone resumes from a disk at a different path. Keep the
disk's size, format, read-only flag, caching and synchronization modes identical.

**Swapping the virtio-fs share at run time: supported API, unproven for macOS guests.** `VZVirtioFileSystemDevice.share`
is a settable property on the running device (`virtualMachine.directorySharingDevices`), and Apple's forum answer says
runtime changes must go through it, recommending `VZMultipleDirectoryShare` for flexibility. No public source shows it
working with a macOS guest's automount (`/Volumes/My Shared Files`), and none shows it after a restore. Plan for both
outcomes:

- Runners need no swap: each slot's snapshot shares a fixed per-slot directory, and the JIT config is written into it
  before restore, so the configuration at restore is identical to the one at save.
- `uvm run -v` tries the swap after resume and checks in the guest that the new directory is visible. If not, fall back
  to copying in with the agent (`put`) for small inputs, or to a cold boot with the real shares.

## Runners with snapshots

Per job: restore the slot's snapshot (2-5 s), deliver the JIT config through the share or `uvm exec`, start the runner,
run one job, stop and delete the instance. Warm standby VMs are no longer needed, and no VM ever runs two jobs. When the
image digest changes, warm up new snapshots for both slots in the background and switch over when they are ready.

## Builds in seconds

A build is fast only when it doesn't redo work. Three mechanisms:

1. **Step cache, like Docker.** Each step's cache key is (parent snapshot key, step digest), where the step digest
   covers the step definition, its env and every file it references. A cached step costs no VM at all. An unchanged
   manifest builds in milliseconds; changing the last step re-runs only that step.
2. **Steps start from a saved state, not a boot.** On a cache miss, restore the parent step's snapshot (2-5 s), run the
   step, then pause, save state and clone the disk (about 1.5 s plus the save). So each changed step costs about 5 s
   plus its own run time, instead of 20-30 s of boot plus a clean shutdown.
3. **Local images need no packaging.** The result of `uvm build` is a local snapshot chain that `uvm run` can use at
   once. Packaging into OCI chunks happens only on `uvm push`.

What can't be fast:

- A step that is slow by nature (installing Xcode, downloading SDKs) takes its own time on a cache miss.
- **Push.** Publishing needs a cleanly shut-down disk (restore, shut down: 5-10 s) and then chunking. With raw disks,
  `uvm` can skip holes with `SEEK_HOLE` but still has to read and hash every allocated region to find changed chunks, so
  push time follows the used size (tens of seconds for tens of GB). With DiskImageKit on macOS 27, each step's writes
  land in an ASIF overlay that holds only changed blocks, so pushing a small change uploads a small overlay. This is
  the strongest reason to adopt overlays after v1.
- **First run on a new host.** The registry holds only disks, so the first `uvm run` of a freshly pulled image
  cold-boots once (20-30 s) to make the snapshot. Doing the warm-up right after `uvm pull` hides it from later runs.
- Anything beyond two VMs at once.

## What other tools do

- **Tart:** `tart run --suspendable` plus `tart suspend` save and restore one VM in place (macOS 14+ hosts), with the
  device restrictions above. Clones with a new MAC lose the saved state and cold-boot.
- **Anka:** long recommended suspending templates so VMs start quickly, and can push suspended templates to its
  registry. Public docs give no Apple Silicon timings.
- **Orka:** suspend/resume only for Intel VMs (Orka 3.6 and earlier); `orka vm push` saves a running VM's state to OCI on
  Apple Silicon.
- **Parallels:** suspend/resume for macOS 14+ guests on macOS 14.1+ hosts.
- **Lume:** no save/restore path documented.

## To measure first

1. State size versus configured memory (decides whether restore is 2 s or 20 s). If it tracks configured memory, take
   snapshots with less memory, or try a memory balloon before saving.
2. Restore with the slot MAC, the vmnet attachment (macOS 26) and a changed virtio-fs share.
3. APFS `clonefile` time on a fragmented 100 GB disk.
4. Restore and resume while another VM is running.
5. Whether restores work from the auto-logged-in LaunchAgent session with the screen locked.

## Sources

- Apple, `saveMachineStateTo`: https://developer.apple.com/tutorials/data/documentation/virtualization/vzvirtualmachine/savemachinestateto(url:completionhandler:).md
- Apple, `restoreMachineStateFrom`: https://developer.apple.com/documentation/virtualization/vzvirtualmachine/restoremachinestatefrom(url:completionhandler:).md
- Apple, `validateSaveRestoreSupport()`: https://developer.apple.com/documentation/virtualization/vzvirtualmachineconfiguration/validatesaverestoresupport().md
- Apple forums, restore error 12 (MAC mismatch, OS updates, locked session): https://developer.apple.com/forums/thread/782007
- Apple forums, save/restore speed and tuning: https://developer.apple.com/forums/thread/828750
- Apple forums, changing shares while a VM runs: https://developer.apple.com/forums/thread/732128
- Apple, `VZVirtioFileSystemDevice`: https://developer.apple.com/documentation/virtualization/vzvirtiofilesystemdevice.md
- Apple forums, VM boot time 20-30 s: https://developer.apple.com/forums/thread/830124
- Eclectic Light, what happens when a macOS VM starts: https://eclecticlight.co/2023/10/21/what-happens-when-you-run-a-macos-vm-on-apple-silicon/
- Tart source (suspend, clone and MAC handling): https://github.com/openai/tart
- MacStadium, Anka setup for CI: https://docs.macstadium.com/docs/setting-up-anka-for-ci-builds
- MacStadium, Orka 3 VM lifecycle: https://docs.macstadium.com/orka/orka3-cli-reference/vm-lifecycle-management
- Parallels, limits of macOS VMs on Apple silicon: https://kb.parallels.com/en/128867
- Apple, WWDC26 session 224: https://developer.apple.com/videos/play/wwdc2026/224/
