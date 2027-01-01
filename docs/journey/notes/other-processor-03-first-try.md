# The engine runs, and Apple's hidden setting is our own plan

27 December 2026, evening. [Design](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-0yh58v/docs/apple-silicon/intel-guests.md), [the private setting](https://github.com/0rg4n1z4t10n/macos-uvm/blob/claude/project-thread-0yh58v/docs/apple-silicon/cpu-emulator.md).

**First Intel code in a VM on Pedro's Mac.** Hybrid Hypervisor's test kernels ran on his M5 Max at the first attempt, with the public right for VMs only. Over nine small jobs it needed 1.09 times as long as Rosetta. One stop under Rosetta costs 16 to 24 µs, so a monitor around Rosetta is out: it could have afforded 5.

**What the other processor bits are worth:** nothing to us. A VM gets Intel's memory order and none of the other three that Rosetta uses.

**A test that failed by luck.** One check wanted to see the one swap of memory accesses that Intel allows, as proof that it looks closely enough. It turned up 0 or 1 times in 400,000 rounds. The proof came another way: with Intel's order switched off, another check saw 1.48 million swaps in 3 million reads, and none with it on.

**Pedro's idea, looked into.** Virtualization hides a setting for a processor emulator since macOS 26. We hoped for a way in and found a mirror: it puts a program into the VM's own memory and starts it in place of the guest, as our engine does.
Left alone, it looks for `runtime_system_arm` beside an internal Rosetta. Apple seems to have such a thing and ships it in none of the five systems we searched.

**How we looked, for the next time.** Programs of Apple say a lot in their texts, and their signatures say what they may do. Both can be read on Linux from Apple's public images, a few hundred megabytes at a time. The one program that we'd have missed that way sits in Xcode, which isn't public without an account; a GitHub Mac has it.
