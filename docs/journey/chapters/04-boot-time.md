# 4. Boot time, step by step

From 77 s to under 2 s on GitHub's Intel Macs, 23 December 20:00 to 25 December 14:00 UTC.
Every setting with its reasons and logs is in [boot-decisions.md](../../boot-decisions.md); this is the story and the order.

**What is counted:** from the start of the VMM to the answer to the first command. The first answer from a web server is tracked separately. Logs up to about noon on 24 December count from the command that starts the VM, which is 0.05 to 0.4 s more; the same start can therefore appear with two figures (`106.log`: 2.01 s this way, 2.07 the other).

## The way down

| When | What changed | First command | Starts, log |
|---|---|---|---|
| 23 Dec, night | Recovery with `launchd`, our program as its job | 77.3 s; 56.3 s in another session | 1 each, `018.log` on 51446616445-live |
| 24 Dec 00:27 | Our own process 1 instead of `launchd` | 35.0 s, 47.3 without | 1 each, `028.log` |
| 03:07 | Kernel messages off the serial line | 23.9 s, 32.2 without | middle of 3, `117.log` |
| 07:00 | With the trimmed firmware and the library cache unpacked | 21.9 s | 3, `119.log` |
| 09:27 | No firmware: the VMM starts Apple's kernel | 10.3 s | 5, `440.log` |
| 09:59 | Timers on time, memory lined up; both found on Linux | 9.0 s | 5, `047.log` |
| 12:30 | Less memory set up by the kernel, disks on virtio | 6.2 s | 2, `061.log` |
| 14:30 | HFS+ root, process 1 without libraries, everything together | 4.0 s, 5.8 for the defaults of that hour | 4, `071.log` |
| 18:41 | 132 drivers left out, fewer pages used | 2.4 s on a quick Mac, 2.6 and 3.0 on an ordinary one | 4, `509.log`, `512.log`, `513.log` |
| 21:18 | Hashes for code only, a shorter list of files to read ahead | **1.8 s** (1.77 to 1.79) on a quick Mac; 3.6 on a slower one | 4, `096.log`; `094.log` |
| 25 Dec 03:35 | Six smaller cuts in the kernel | 2.01 s middle (1.59 to 2.18) | 5, `106.log` |

The rows come from different Macs, so the steps are only roughly comparable. The gain of each change below was measured in turns on one Mac wherever that was possible.

**The owner's targets:** 3 s at first, then "2.5s inside a VM and 1s on bare metal" (24 December 15:52), then 1 s on GitHub's worst Macs, as the task of lowest priority (25 December 04:11). The second was reached the same evening on quick and ordinary Macs, not on slow ones. The third is open.

## What we saw, in the order in which it mattered

### 1. The first 15 s: `launchd`

Of the time after the kernel, 30 s went by before our program ran: `launchd`'s boot tasks, about 13 s, then some 27 services started one by one, about 13 s, and the backlog of the serial line, 6 to 14 s.

- Making the log quieter with `launchd`'s own switch did nothing.
- Its restore mode, seen working in 11.7 ms in someone else's log, was slower than a process of our own here.
- **What worked:** a small program of ours is process 1. It mounts the disks, starts our agent and the network. `launchd` can still take over later, on demand ([chapter 5](05-recovery-and-layers.md)).

### 2. Eight seconds of printing

Each character on the serial port stops the VM once, and a start prints about 30 KB. Without the kernel's messages there: 23.9 s against 32.2. The price is that a hanging start says nothing, so we learned to read the messages from the VM's memory instead.

### 3. The library cache

macOS keeps the code of its system libraries in one large file, compressed on the disk. Unpacked, process 1 gets to the first command in 3.3 s instead of 4.5. A smaller signature for it gave 0.3 s. Later:

- hashes only for the parts that hold code, 0.5 s from process 1 on together with a shorter list of files to read ahead;
- the signature in two parts, the small one first and the full one after the first command, 0.2 to 0.3 s. That one had a bad side effect, told [below](#a-gain-that-killed-programs).

### 4. The firmware

8 to 15 s, all of it avoidable: [chapter 2](02-direct-boot.md).

### 5. The insight: count the stops

On GitHub's Macs, which are virtual machines themselves, a stop of our VM costs 70 to 130 µs, where a physical Mac needs a few. A first count showed 71,000 stops in one start. From then on the question was no longer "what is slow" but "what makes the VM stop":

- **The first use of each 4 KB page of memory** is one stop of 0.11 to 0.13 ms. A start used some 26,700 pages. They come one after the other, whatever the number of processors.
- **Device registers**: old disk controllers need many accesses for each request. Disks on virtio saved 0.1 to 1.2 s, depending on the session.
- **Timers**: macOS may end an ordinary thread's wait up to 1 ms late, so every timer of the VM was that late. Found on Linux, where the same VMM ran without this.

So most cuts of the second day are memory that isn't touched:

| Change | Why it helps | Gain, measured |
|---|---|---|
| Records for 512 MB of memory at first, the rest 5 s later | 56 bytes for each page of 4 GB are 52 MB of first uses | 1.7 s of the kernel's memory setup |
| No zeroing of memory that is new | it is zero already | 1.3 s of the same stage |
| Drivers that a VM can't need left out | their lists are read, their headers relocated | 1.4 s, then more with 132 fewer |
| The kernel's symbol table left out | it is given back page by page later, each time with a message to all processors | 1.3 to 1.5 s in its stage |
| 2,048 headers for disk buffers instead of 21,000 | 1,446 pages fewer | part of 2.46 to 1.8 s |
| A process 1 without libraries | the library loader looks for about 1,000 files | 0.4 to 1.1 s, "a lean, not proof" |
| HFS+ instead of APFS for the root | APFS waits for more of the system before there is a root | 0.37 s |

Together from 5.31 to 3.62 s, middle of seven starts each on two Macs (`505.log`).

**The first start under 2.5 s** was at 19:24 on 24 December: 1.92 and 1.99 s, on a quick Mac.

### 6. The network

The first answer from the web took much longer than the first command. Two causes:

- The network card gets its name from a macOS service that needs `launchd`. Our own program names it now, by a change of a few bytes in the loaded driver: ready after 0.3 to 0.6 s instead of 5.4 to 7.4.
- The first name lookup loaded 212 libraries to ask whether a VPN has to be woken. Without that: 5.13 s against 7.34 to the first web answer. As it changes a file of Apple's, each Mac makes this change for itself; an image in a registry never has it.

With both and the later cuts, a web answer as the VM's first command came after 2.03 to 2.24 s (`195.log`).

## A gain that killed programs

The library cache's signature in two parts saved 0.16 to 0.3 s. Then a test started 33 programs at once as the first command: 17 to 23 of them were killed at random.

- **First explanation, wrong:** only programs with one special mark are affected. In fact all programs with the usual strict signing marks are, many of Apple's among them.
- **First cure:** hold the first command back until the full signature is there. Works, costs 0.13 s of the 0.16.
- **Second cure:** one more change in the loaded kernel, so that a page without a hash yet ends no program. Afterwards 20 of 20 starts were clean. (Reports along the way say 9 and 10 of 10; the count grew as sessions ended.)
- Release 0.0.6 kept one signature for safety; the two parts became the default for the releases after 0.0.7 (2.66 s against 2.87, middle of twelve pairs). On macOS 26 the kernel change doesn't find its place, so those images keep one part.

## Gains that weren't

A quick start on a quick Mac looks like a success. These looked good once and then didn't:

| Idea | First | Then |
|---|---|---|
| Waiting processors use memory pages ahead | 3.49 s against 4.18, faster in 3 of 3 | on the later setup 4.72 against 3.74, slower in 4 of 5 |
| The prepared kernel kept as a file for the next start | 2.90 s against 3.42, faster in 5 of 5 | two Macs were lost around such starts; off |
| 1,024 disk buffers | 7 MB less memory | process 1 took 3.5 s instead of 2.1, reason unknown; 2,048 is fine |
| A newer call in Apple's framework to run a processor | 33.1 s against 40.5 for 400 MB of first uses | several Macs went silent with it |

More of them in [dead-ends.md](../dead-ends.md).

## 2 MB pages: the largest gain that isn't shipped

If each first use of a page is a stop, bigger pages mean fewer stops. Asking Apple's framework for one large entry lost the Mac each time. Taking the memory in blocks of 2 MB while telling the framework about 512 small pages worked, from a helper program, `uvm-mem`:

- average Mac: 1.16, 1.00 and 1.06 s against 2.24, 2.14 and 2.39 (`543.log`);
- the first slow Mac: middle 1.76 against 4.73 s over five pairs (`554.log`). Over all seven pairs of that session the middle values are 1.76 and 4.37, with one start of 6.43 s that nobody can explain.
- **Isolation:** the helper hands memory from one VM to the next, so it must be cleared. 0 of 3,118 blocks held anything, also after killed VMs; the same test with clearing switched off caught 620 of 625.
- Why it's off: a Mac runs out of such blocks. After 25 minutes of use a start took 12.6 to 15.8 s; there is a limit for that now. The helper also keeps the memory for itself.
- **On macOS 26** the helper got only 0 to 194 MB on GitHub's Macs. No gain can be promised there; the tests for leftovers passed (`001.log`, `002.log` on 51799265674-kernel26).
- **Tried and dropped:** each VM taking its own blocks (two Macs lost), filling the rest in the background, making the last start's blocks ahead (slower).

## Where one start's time went

On a quick Mac on 24 December, before the last cuts, 4.03 s to the agent's answer ([BUDGET.md](../../../vmm/kernel/BUDGET.md)): 2.2 s for some 18,000 first uses of a page, 0.6 s for 270 disk reads one after the other, 0.4 s for scripts around the VM, 0.3 s for the library cache's signature, 0.15 s for the VMM itself, the rest in pieces below 0.15 s.

The same path on a physical Mac was **estimated** at 0.88 s. On the owner's M5 Max, a Mac of another architecture, the first command later came after 0.14 s, **measured** ([chapter 11](11-apple-silicon.md)). No physical Intel Mac has been measured.

## Security checks as the price

On 25 December at 01:41 the owner allowed switching off checks inside the VM where it saves time, "as long as you give an option to reenable it". Two lessons:

- Most didn't save anything at the start. With kernel protections off the first command took 2.47 s against 2.54, which is noise. The code signing driver makes no difference to the start, but 6 s to the first answer of a program signed by a developer.
- Every such change has its own switch, all listed under S1 to S14 in boot-decisions.md. A mode that turns them all back on, `--secure`, is written and waits for its release.
