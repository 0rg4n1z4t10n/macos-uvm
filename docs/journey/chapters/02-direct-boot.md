# 2. Direct boot: the VMM starts Apple's kernel itself

24 December 2026, 01:20 to 10:00 UTC.

## The idea

At 01:17 a start took 35 s, and 17 to 19 of them passed before the kernel ran: firmware, OpenCore, Apple's `boot.efi`. The owner asked how Apple's own `container` tool starts Linux VMs so fast. It has no firmware: the host puts the kernel into memory and jumps to it. The same for macOS became the main goal of the night.

## Step 1: a copy of the moment

Nobody had written down what the macOS kernel expects from its boot loader on Intel. So our VMM saved the processor's registers and the guest's memory at the moment when `boot.efi` hands over, and started a new VM from that copy.

- It worked at 01:59: `kload 13.1 13.1 28.2 36.7 38.1` seconds. It was no faster, as reading a copy of 3 GB took 13 s.
- It proved that a VM needs no firmware to run macOS, and it gave us something to read: the arguments, the memory map, the device tree.
- Reading the registers through the framework's interface locked the VMM up; they had to be read directly.

## Step 2: building the hand-over ourselves

The loader (`vmm/hv/src/lib/firmware/kcboot.c`) puts the kernel and its drivers, one file of 66 MB, where they belong and makes everything else: arguments, a device tree like `boot.efi`'s, a memory map, a stand-in for the firmware's services, ACPI and SMBIOS tables. Then it enters the kernel in 32-bit mode with paging off.

**It stopped after the drivers had loaded, with nothing on the screen.** Guesses that were wrong:

| Guess | What disproved it |
|---|---|
| The number of processors | the same with one |
| Memory | a trace put the stop inside `OSKextRemoveKextBootstrap` |
| A lock held by another thread | a dump of all the kernel's threads |
| The form of our hand-over | our own build of the public kernel source went past that point with the same loader, first on Linux at 07:03, then on a Mac |

At 07:28 **our own kernel reached a shell without firmware** (27.5 s with heavy tracing, 57.4 through firmware with the same tracing; `304.log` on 51527756360-kernel). So the fault was in the difference between Apple's kernel and the public source.

**The cause.** A dump of the stuck VM's memory, read with Apple's debug symbols, showed the waiting thread in `bootstrapPublishPlatformData`. That function isn't in the public source. It waits for the machine's ID, which on Intel appears only when a settings store has registered and when the loader has passed `system-id`. `boot.efi` does both. We did neither.

**The fix:** a random ID for each VM, kept with it, and a settings store that is always empty. At 08:38 Apple's unchanged kernel reached a shell in **16.3 s, against 39.3 through firmware** (`042.log` on 51534223624-kboot). Nothing in the kernel had to be patched.

**A trap on the way:** eleven scripts in a row ran an old build of the VMM, because a session doesn't rebuild it by itself (030 to 041).

## Step 3: series, not single starts

| Series | Direct | Best firmware way, same session |
|---|---|---|
| Our kernel, 5 rounds (`412.log`) | 8.87 8.39 7.69 8.01 7.92 | 27.71, no answer, 18.77 18.07 18.27 |
| Apple's kernel, 5 rounds (`440.log`) | 9.87 10.26 10.76 10.04 10.45 | |
| Apple's kernel after timer and memory fixes (`047.log`) | 8.90 8.95 8.20 9.70 8.98 | |

**Decision, 08:38:** Apple's own kernel is the product's way. Each Mac takes it from Apple, and nothing of Apple's has to be published. Our own kernel stays a tool for finding what costs time.

## What the firmware work gave

Four hours went into the firmware beside this, in case the direct boot failed:

- The stock firmware asked a keyboard controller 26,000 times and wrote through 195 MB of freed memory. Without that the kernel's first line came after 10.9 s instead of 17.4.
- Our own firmware from scratch reached 7.2 s, with 144 port accesses instead of 232,106. The direct boot made it unnecessary the same day.
- `boot.efi` gave up in about 1 of 26 starts. It picks a random address for the kernel, and some lie where the firmware keeps its own memory. Moving that memory to 1 GB cured it; a test tries all 256 addresses.
- The trimmed firmware stays as the way back for systems that the direct boot can't start.

Sources: [vmm/README.md](../../../vmm/README.md) "Direct kernel boot", [boot-decisions.md](../../boot-decisions.md) entries 7, 8, 12 and 13.
