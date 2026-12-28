# Virtualization's private processor emulator, and who holds its rights

27 December 2026. Pedro's idea: take the emulator setting that Virtualization.framework hides, pair it with the Intel Mac firmware that lies beside it, and start Intel macOS on Apple silicon that way.
The first look at the setting is in [rosetta-options.md](rosetta-options.md), the firmware's story in [virtualmac1-1.md](../research/virtualmac1-1.md).

**The setting is real, and it works the way our own plan does.** It puts a program into the VM's memory and starts that in place of the guest. The public Hypervisor.framework lets us do the same with no private right, so we lose nothing by building it ourselves.

**Apple seems to have a Rosetta for whole systems, and doesn't ship it.** Without a file of one's own, the setting opens `/usr/local/libexec/rosetta/runtime_system_arm`. `/usr/local` in Apple's programs is where its internal builds keep things. The file is in none of the five public systems that we searched by name: 26.0, 26.6.2, 27.3.1 and the betas of 27.0 and 27.4. It isn't on Pedro's Mac either [M]. Rosetta's own disk, which each restore image has since macOS 27, holds Intel's libraries and their translations, and no such file either [M].

All of this comes from reading Apple's public files, not from running anything. [M] marks what we read there ourselves, [G] a guess.

## How the setting works

`_VZCustomCPUEmulatorConfiguration` takes a file, a size and a text of options. The framework hands them to its helper, `com.apple.Virtualization.VirtualMachine`, as `com.apple.virtualization.cpu_emulator.custom` with four values: `emulator_file_descriptor`, `memory_address`, `memory_size` and `options` [M].

What the helper of 27.3.1 does with them [M]:

1. It adds a region of `memory_size` to the VM's memory at `memory_address`, named "CPU Emulator". Without a choice it lies right after the VM's own memory.
2. It loads the file there as a plain binary, with the loader that `_VZBinaryBootLoader` uses, and starts the first processor in it.
3. It writes a block of 0x148 bytes near the end of the region and gives its address in `x0`. The offsets are read, the meanings follow from what is put there:

| At | What |
|---|---|
| 0x000 | 1, the version |
| 0x008 | what the guest would have found in `x0` |
| 0x010 | the other registers |
| 0x108 | where the guest would have started |
| 0x110 | the emulator's own region, 32 bytes: address, size, kind, address of its name |
| 0x130 | how many other regions there are, then the address of their list, with the same 32 bytes for each |
| 0x140 | the address of the options |

So the emulator is **not a library in a Mac program**. It is a small system inside the VM that gets the guest's first registers and a map of its machine, and runs the guest from there. That is the design of [Hybrid Hypervisor](intel-guests.md)'s monitor too.

| macOS | Has the setting? |
|---|---|
| 13.6, 14.0, 14.6, 15.0.1, 15.5 | no [M] |
| 26.0, 26.6.2, 27.3.1 | yes, in the half for Apple silicon only [M] |

## Which processor would the guest see?

Whichever the file implements. Virtualization gives it an ordinary Arm processor and asks nothing about the guest's [M]. The name `runtime_system_arm` leaves open what Apple's own file translates: Arm may be the host's processor or the guest's [G].

## Does it fit the Intel firmware?

Only on paper. `VZG11.fd` expects a PC around it, and the half of the helper for Apple silicon has none: no SMC, no Intel chipset, no Intel interrupt controller. Neither the firmware nor the Intel macOS guest type is named in it [M]. An emulator file would have to be the Intel processor and the PC.

| | Virtualization's setting | Ours on Hypervisor.framework |
|---|---|---|
| Runs a translator inside the VM | yes | yes, the same way |
| Right it needs | `com.apple.private.virtualization` | `com.apple.security.hypervisor`, public |
| PC devices | none, the emulator has to be them | [our Intel VMM](../../vmm) has them |
| macOS on the host | 26 or later | 15 or later, for Intel's memory order |
| The firmware `VZG11.fd` | could be loaded | could be loaded too, from the user's own macOS |
| Start | through Apple's helper | our direct start, without firmware |

**The pairing therefore becomes ours:** the engine in the place of the emulator file, our Intel VMM in the place of the helper, and `VZG11.fd`, read from the user's own system, as the way to start systems unchanged. The fast start needs no firmware.

## Who holds the rights?

Read from the signatures of the programs on the system disks, and on a GitHub Mac (26.7.3) also those of Xcode 26.6: 4,688 programs of 13.0, 5,667 of 27.3.1 [M]. 110 more of 27.3.1, WebKit's among them, are packed in a way that our reader doesn't know yet.

| Program | Right | What it is for, and what one may choose |
|---|---|---|
| Virtualization's helper `com.apple.Virtualization.VirtualMachine` | `com.apple.private.hypervisor`, `com.apple.private.virtualization` and three more under it | Runs every VM of the framework. It takes its orders from the program that started it, and asks for *that* program's rights: "Restricted devices require the com.apple.private.virtualization entitlement." |
| Its helper for plugins, `PluginLoader` | `com.apple.private.virtualization.plugin-loader` | Loads plugins for VMs of programs with their own right for that |
| `vrevm`, in `/System/Library/SecurityResearch` | `com.apple.private.virtualization.security-research` | Runs Apple's Private Cloud Compute system for researchers. One may choose processors, memory, network, start arguments, a kernel of one's own. It builds a Mac of Apple's own kind; no emulator, no Intel. Its licence, for that research only, has to be accepted first |
| `pccvre`, beside it | none but bridged networking | The front end for `vrevm` |
| `CoreDeviceService`, installed with Xcode 26.6 | `com.apple.private.virtualization` | Starts, stops, pauses, snapshots and exports virtual devices, by its names. It may read product files from folders such as `/AppleInternal/Library/VirtualProducts`. The top level of its public tool, `devicectl`, lists `device`, `diagnose`, `list` and `manage`, nothing for making a VM; we didn't read the help below that. No emulator and no Intel in its names (read on a GitHub Mac with macOS 15) |
| `remoted` | `com.apple.private.virtualization.private-vsock` | Talks to VMs over a private socket |

In 13.0 the helper is the only one, with `com.apple.private.hypervisor`.

**None of the programs we could read offers the setting.** The helper has the right, but only does what its caller may ask for. So there are no steps to try here, and we stop at that: no code in Apple's programs, no use of their services under a false name.

Virtualization's classes also have a private switch by the name of `_setTestIgnoreEntitlementChecks:` [M]. It is Apple's own aid for tests. We note it and leave it alone: using it to get past a check is what we don't do.

## With a Mac whose owner has switched the checks off

Apple's own settings: `csrutil disable` in Recovery, then the start argument `amfi_get_out_of_my_way=1`, which many describe and Apple doesn't document. On Apple silicon both belong to one installed macOS, so **a second macOS on its own volume** keeps Pedro's daily one as it is. That second system has no protection worth the name: nothing private on it, and both settings back when the tests are done.

| We sign | With |
|---|---|
| our probe `bits` and our VMM | `com.apple.private.hypervisor` beside the public right |
| a small starter of our own | `com.apple.private.virtualization` and `com.apple.security.virtualization` |

The first five things to try:

1. **`bits` with the private hypervisor right.** Which processor settings and faster exits open up? This one could make our own engine faster, or show that nothing is missing.
2. **A 50-line emulator file** that writes its block and registers to the serial port. That checks the table above, and shows what Virtualization gives an emulator.
3. **The engine's monitor as the emulator file,** with the same test kernel and jobs as in the [first try](../../intel-guests/first-try). Is a trip to Apple's helper cheaper than one to our VMM?
4. **The setting without a file.** The message says what is missing, and whether a later macOS brings it.
5. **The same gains with the public right alone.** What can't be had that way stays out of the product, since nobody else's Mac allows it.

## What this changes

Nothing in the order of work in [intel-guests.md](intel-guests.md), but two doubts are gone: the private setting would not save us the engine, and Apple itself builds this the way we plan to. **Look for `runtime_system_arm` in each new macOS and beta.** Should Apple ever ship it, the picture changes at once.

## Sources

Apple's public restore images of macOS 13.0, 13.6, 14.0, 14.6, 15.0.1, 15.5, 26.0, 26.6.2 and 27.3.1, read in parts from Apple's server by [`intel-guests/entitled`](../../intel-guests/entitled) with the reader of `compat/virtualmac1`. Nothing of them was run or kept.
The names of the classes: [tmc/apple](https://github.com/tmc/apple), MIT. The code was read with [Capstone](https://www.capstone-engine.org), BSD.
