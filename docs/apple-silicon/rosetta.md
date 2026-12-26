# Intel programs in the VM: Rosetta

As of 26 December 2026. No Intel program has run in the VM yet.

| Piece | State |
| --- | --- |
| Rosetta's own files: `/usr/libexec/rosetta` (`oahd`, `runtime`, `translate_tool` and helpers, 1 MB), `/Library/Apple/usr/libexec/oah` (`libRosettaRuntime`), `/Library/Apple/usr/lib/libRosettaAot.dylib` | Not in recovery. Taken from the Mac for the first try, of macOS 26.7.2 |
| `oahd` and `oahd-root-helper` as launchd's jobs | Load; not asked for yet |
| The library cache for Intel programs and its translation (`dyld_shared_cache_x86_64*`, `aot_shared_cache*`) | The largest part: with Rosetta's files 11.6 GB from the Mac |
| `/usr/lib/dyld` with a part for Intel | Recovery's has only the ARM one. A file with both parts works, each with its hash in the trust cache |
| The kernel's hand-over | Loads the program, the Intel dyld and the runtime. At the first step in user mode the VM starts again, twice of two. Cause open |
| Intel's memory order | Hypervisor.framework gives the guest the switch (`ACTLR_EL1`, bit 1). Set for all processors: 0 of 2,000,000 rounds out of order, against 35,045 without. Whether the kernel can switch it for each program is open |

What to find out next, in this order: the kernel's last words, which 0.0.27 brings into the next start; the same with parts of the VM's own macOS version; then the tests in
`rig/x86`: exit code, threads and memory order, signals, code made at run time, speed against the native run, a command line tool, an app with a window.

Rosetta should be a layer of its own, since it costs gigabytes and an image without it needs none of them.
