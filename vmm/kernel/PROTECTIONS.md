# The guest kernel's protections, and what they cost

Pedro's rule of 25 December 2026: speed comes first, also at the cost of protections inside the VM, as long as each can be switched on again and is written down here. `UVM_VMM_SECURE=1` brings
all of them back. This is about the guest's own checks. What keeps the guest away from the Mac is not touched. Code signing and AMFI are in `vmm/guest/DECISIONS.md`.

The first column of figures is from the VMM's samples of one start on an ordinary Mac (`trace-new+ready-p` on `vmm-logs/51671074067-kernel`): processor time of all four processors up to the first
command, so the start can save less than that. "Measured" is the first command's answer from the VMM's start, in turns.

**Result: none of them goes off.** The three that the kernel starts without cost no time that shows: 2.47 s against 2.54 in the middle of six rounds, with every stage up to the agent within 0.05 s either way
(`531.log` on `vmm-logs/51707019342-kernel`: 1.92, 2.45, 2.06, 4.28, 2.49, 2.87 against 2.61, 2.16, 2.48, 2.37, 2.67, 2.72, a Mac with 36 to 41 ms). Most of their work runs on the other processors while the first one waits
for something else. The switches stay for a Mac or a macOS version where that is different.

For each command they matter even less. 100 times `/bin/ls` take 0.7 to 1.3 s, with and without the three. Of the 11 ms for each, the samples show 24 % for page faults, 20 % for setting timers, 3.6 % for the
sandbox, 4.5 % for all policy modules together and 1 % for the hashes of pages.

| Protection | What it does | In the samples, ms | Measured | Off by | Who needs it |
|---|---|---|---|---|---|
| Read-only list of loaded kexts (`OSKext::updateLoadedKextSummaries`) | After each of some 80 kexts the kernel writes the whole list again and makes its page writable and read-only, each time with a message to every processor. Panic reports and stack shots read the list | 100 | with the next two and DTrace 0.07 s, within the noise | `UVM_VMM_PANIC_KEXTS=0` | Panic reports that name kexts; kernel memory counted per kext |
| Sandbox, with AppleMatch, quarantine, AppleSystemPolicy, KextAudit, EndpointSecurity and the application firewall | Each a policy module that is asked at file, process and network calls | 78 + 20 | the kernel stops before the root disk without them (`532.log`), so not possible this way | `UVM_VMM_SANDBOX=0` | `sandbox-exec`, which SwiftPM and Homebrew use; system services with a sandbox profile; security products; quarantined downloads |
| Crypto self tests (FIPS) | corecrypto checks its own code and algorithms when it starts | 38 | see above | `UVM_VMM_SELF_TESTS=0`; the boot argument `fips_mode` changes nothing | Only a guest that has to prove FIPS mode |
| Types kept apart in the heap (`kalloc_type`) | Sorts 3,000 allocation types by name so that freed memory isn't used again for another type | 111, of it 35 to 45 for the names | | nothing yet | Protection against kernel exploits |
| Page tables without the kernel for programs (Meltdown) | Another set of page tables at each entry to the kernel | no exit from the VM, about 0.1 µs each | not tried | no switch in Apple's kernel | Programs that don't trust each other |
| Processor workarounds (`cwad`) | Processor bugs | no exit from the VM | not tried | `cwad` | as above |
| Memory zeroed before use | New pages for programs and the kernel | the first use costs the same | skipped where the VM's memory is new (`FRESH_*`) | | |
| Kernel text and constants read-only | Once, with large pages | under 5 | not tried | `dataconstro=0`, `wpkernel=0` | |

Not a protection, but the same question:

| Part | In the samples, ms | Measured | Off by | Who needs it |
|---|---|---|---|---|
| DTrace's probes and the kernel's list for them | 28 | see above | `UVM_VMM_DTRACE=0`, which also sets `dtrace_dof_mode=0` | `dtrace`, `instruments` in the guest |
