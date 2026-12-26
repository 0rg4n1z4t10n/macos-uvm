# One VM, guest after guest

For `uvm-vmm` on GitHub's Intel Macs, which go silent after some 17 VM starts ([`silent-macs.md`](silent-macs.md)). Designed and built for Linux with KVM on 26 December 2026 by the host files stream. On a Mac it has only been compiled so far.
It is off unless `UVM_VMM_KEEP` names a keeper.

**Paused on 26 December, 22:20 UTC.** Start speed and Apple silicon come first now, and this helps neither. What works and what is open is below. No kept macOS guest has run on a Mac.

## What it rests on

`vmm/tools/hvkeep.c` made one VM with four processors and used them 200 times, on one Mac (`056.log` on 52010843493-hostbase). Each round ran for a second, on all of the Mac's processors, with some 11,000 exits, and was stopped by `hv_vcpu_interrupt`.
120 of the rounds were like a new guest: first state of the processors, new memory. The Mac answered to the end and for the minute after. Bare VMs like these, made anew for each round, silenced a Mac after 25.

| Known | Not known |
|---|---|
| Processors that are kept can run, stop and get new memory hundreds of times | Whether a macOS guest wears a Mac out in another way as well |
| All of it works through Apple's public calls | Whether a second Mac does the same: this was one |

## How it works

Apple's hypervisor ties a VM to its process and a processor to the thread that made it. So one process has to stay, with its threads, and guests have to come to it. All of it is in `vmm/hv/keep`.

1. **`uvm-keeper`** (`keeper.c`) has the VM and a thread for each processor, and waits on a socket. The first guest that needs a processor makes it, the later ones find it. A guest with fewer leaves the others waiting, one with more adds some.
2. **`uvm-vmm-core` stays what callers start** (`client.c`). It looks for a keeper, starts one if there is none, and hands over its arguments, environment, folder and open files. Then it stands in for the guest: same process number, signals passed on, same exit status or death by the same signal.
   It ends when the keeper has let go of everything of the guest's, so a disk or a port is free again as before. If it is killed, the keeper ends the guest.
3. **Each guest gets a fresh copy of the VMM's code.** The VMM keeps its state in the global variables of 46 source files. Setting them back one by one would miss some. As a library (`uvm-vmm-guest.so`, the same sources with `UVM_KEPT`), copied and loaded anew for each guest, it starts with all of them new.
4. **Where no keeper can take a guest, it runs in its own process as today:** a keeper that is busy, a folder that isn't safe, a file number that is taken.

## What is put back between two guests

The library has its own versions of the C library's calls that leave something behind (`guest.c`): `malloc`, `open`, `mmap`, `pthread_create`, `exit` and some 40 more. The VMM's sources didn't have to change for it.
They keep count, and the end of a guest puts everything back. The build fails if the VMM starts to use such a call that isn't among them.

- **Memory:** everything the guest had mapped is unmapped and given back to the system. New memory comes zeroed. `malloc` always gives zeroed memory, and `free` clears what it takes.
- **Processors:** the first guest's processor is remembered as the hypervisor made it: every register, floating point, VMCS fields, model-specific registers. For each later guest all of it is written back and read again. If one value differs, no guest starts on it and the keeper ends.
  On KVM the vCPU also finishes the last guest's access first, which would otherwise change the next guest's registers.
- **Threads:** a thread that waits is woken and leaves. Processor threads go back to the keeper and clear their stack.
- **Files, folders, signals, timers, vmnet's interfaces, streams of file events:** closed, stopped or set back.

**If a thread or a processor doesn't end within 2 seconds, the keeper ends itself** and the next guest gets a new one. That costs a Mac one more VM start, as today, and never a guest on leftovers.

## Who shares a keeper

One user, one job, one name, one build. The user and `SUDO_UID`, GitHub's run, attempt and job, the runner's `RUNNER_TRACKING_ID`, the name in `UVM_VMM_KEEP` and the library's file all have to be the same. The keeper checks the user of each connection, and its folder is closed to others.
`sudo` drops GitHub's variables. So whoever starts `uvm-vmm-core` with `sudo` has to put the job into the name.

| Where | Kept? |
|---|---|
| `UVM_VMM_KEEP` not set, empty or `0` | never |
| Apple silicon, and a Mac that isn't a VM (`kern.hv_vmm_present`) | never, whatever the variable says |
| An Intel Mac that is a VM, with a name | yes |
| Linux with KVM, with a name | yes, for the tests |

A keeper serves one guest at a time and ends 10 minutes after its last one (`UVM_VMM_KEEP_IDLE`, in seconds). GitHub's runner ends it with the job, as it does with everything that carries its `RUNNER_TRACKING_ID`.

## Tests on Linux

`.github/workflows/vmm-keep.yml`, on every push that changes the VMM.

| Test | Result (run 52017119137, 26 December) |
|---|---|
| `keep.py marks`: a guest puts a mark into all memory, its registers, floating point, the MSRs it can write, clock chip, interrupt controllers, timers, PCI cards. It ends in one of five ways: power off, reset, triple fault, `SIGQUIT`, `SIGKILL`. Then a guest looks before it touches anything | six times out of six, all 301 lines are the same as in a new VM's first guest |
| The same look inside the guest that left the marks, to show that it would see them | 23 lines with marks, 68 lines differ |
| The keeper's own memory, searched after each such guest for the mark, and for a word from the guest's environment and command line | neither found, six times out of six |
| `keep.py -n 100 starts`: our test kernel with four processors and all its checks, one after the other | 100 of 100 good in one keeper, which stays at 5.3 to 5.8 MB, 6 threads and 15 files |
| `keep.py keepers`: who shares one | all 20 checks good: another job, run, name or user never does, `0` and unset never do, a second guest at the same time runs on its own |
| `keep-devices.sh`: a Linux guest with disks, network card, vsock, published ports and shared folders | good as the first guest and after 41 others |
| The same script: 30 guests that load nine disks, network and vsock | 30 of 30 good |
| The same script: guests that are stopped in the middle of writes | **not good**, see below |

The test kernel leaves out `smp-init-again` (a processor that is started a second time), as it does without a keeper. A guest that does nothing takes 31 ms from start to end with a keeper and 36 ms without.

### Open

- **`SIGQUIT` while every disk is written to:** that guest (`stop-1-quit`) wasn't over after 120 s and had to be killed. The keeper took the next guests. Without load `SIGQUIT` works. Cause unknown.
- **One hang of a first guest:** in run 52015154493 the Linux guest, the first in its keeper, didn't end in 14 minutes, although `timeout` should have stopped it. The next run of the same test was good. Perhaps the same cause.
- A guest with another number of processors in the same keeper: not tested, since KVM can't change a processor's CPUID after it has run. On Linux such a guest gets a keeper of its own.
- **The VMM without a keeper**, with these sources (run 52017119141): our test kernel, our own XNU, the firmware, 60 stops during writes and the unit tests are good. Two steps failed once each:
  vsock connections timed out under full load, and the Linux guest's `net-tcp` was refused by the test's own server after four good runs. The load step has failed on other branches before. Before a merge both should be repeated.
- Everything on a Mac: the reset of a real processor, vmnet, file events, signing.
- **Unloading the library on a Mac.** macOS may keep a library loaded that uses Dispatch, thread variables or Objective-C (the VMM stream's warning). Each guest would then leave a copy in the keeper, with its global variables. On Linux the copy goes.
  If macOS keeps it, the library has to clear its variables at the end, and a keeper has to end after a number of guests.


A test for Apple's calls (`vmm/hv/tests/test_kept.c`) runs the Mac's part against a made-up Hypervisor.framework: after marks in every field and register the next guest starts with exactly what the first one had, and with a field that can't be put back none starts.

## What it costs and brings

- A crash of the VMM takes the keeper with it, not only its guest. The next start makes a new one.
- Two guests, one after the other, share a process. A guest that breaks out of the VMM could wait there for the next one. Without a keeper it would have the user's rights on the Mac all the same.
- For users: a job on GitHub's Intel Macs could start any number of containers. Today it's 12 to be safe.
- For us: sessions wouldn't have to end after 12 starts.
- It does nothing for Apple silicon, where uvm uses Apple's Virtualization framework.

## Another way, proposed by the VMM stream

No library: one VMM process keeps the VM, its processor threads and its device threads, resets the devices as a guest's own restart does, clears the memory and loads the next kernel.

- **For it:** much less new code, no question about unloading, each device stops through a function of its own.
- **Against it:** it only takes a guest with the same disks, cards and shares. Everything the VMM remembers has to be set back by hand, and what is forgotten reaches the next guest. The library starts with all of it new.

Decide before this goes on. The first Mac session can tell whether the library is needed: `hvkeep` made one VM and four processors and wore nothing out, but it didn't separate the cost of the VM from that of the processors.

## Next

1. **One Mac, macOS guests:** up to 40 starts in one keeper, a line for each. It goes past the limit of 12 starts, so it needs the coordinator's word. If the Mac goes silent before 25, the design is dropped.
2. **uvm's own tests** with a keeper, then a release with it on for GitHub's Macs.
