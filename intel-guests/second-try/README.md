# Second try: our Intel VM on an Apple silicon Mac

The [first try](../first-try/README.md) ran the engine's own tests. This one runs `uvm-vmm`, our VMM, with that engine in place of an Intel processor, first with kernels that we built ourselves, then with Apple's.

`./run.sh` does all of it, `./run.sh STEP...` a part. Each start ends by itself or after its time; every line of a start is in `results/`, with its time in ms.

| Step | What runs | Longest | Needs |
|---|---|---|---|
| `devices` | Our test kernel: disks, interrupts, clocks, 1 and 4 processors. Known to fail: `single-step`, `watchpoint`, `trap-nm`, `trap-xm`, `trap-gp-msr`, `mmio-lapic`, `pic-*` | 3 min | |
| `mavericks`, `sequoia` | The kernels of 10.9.5 and 15.6, built from Apple's public source, to our own first program, 5 times each | 5 min | |
| `where` | The same once more, with the engine's count of where its time goes | 1 min | |
| `kept` | Both, 6 times each: the first start writes the engine's translations to a file, the others begin with them | 5 min | |
| `several` | Both with 4 processors, 5 times | 5 min | |
| `apple` | Apple's own recovery system of 10.15.7, to a shell in single user mode, where it says its version and restarts. 4 starts, the second with the first one's translations. If the first doesn't get to the shell, two more models of processor are tried, then it ends | 10 min | 0.5 GB from Apple's server, once; about 5 GB of disk |
| `speed` | The same twelve small jobs ([`speed.c`](../speed/speed.c)) natively, under Rosetta and in 10.15.7, there with an older and a newer model of processor, then each once more with the engine's count of where its time goes. The table is `results/speed.txt` | 5 min | What `apple` downloaded |
| `fixed` | A program started 60 times with the addresses that macOS draws anew for each, then with the same ones each time, by the setting that debuggers use for a program they start. Natively, under Rosetta and in 10.15.7; the engine's counts for the second. The table is `results/fixed.txt`, in ns a start: best, first | 1 min | The same |
| `agent` | 10.15.7 as uvm starts it on Intel Macs: our own first program in place of launchd, and the agent behind a small disk, as this macOS has no vsock. Once, from a shell, the recovery puts our three programs on a copy of its disk. Then four starts on one copy, two with 1 processor and two with 4: a first command, the version, a file that the starts before left on the disk, an address for the network card, a name looked up and its web server asked, and a stop. The commands are in `guest/steps`, the answers in `results/agent-N-steps.txt` | 5 min | The same |
| `build` | Apple's command line tools for 10.15 (clang 12) out of Apple's two packages: once, the VM puts them on a disk of their own, without Swift, Python and the debugger. Then the same small program and the same 23 files of C, a part of uvm, are built with them on the Mac itself, under Rosetta and, in two starts, in the VM: one file at a time, then four. The first start gives programs random addresses, as macOS does, the second fixed ones (`uvm.aslr=0`). `guest/build` has the commands, `results/build-here.txt` and `results/build-random-steps.txt` or `-fixed-` the times, `-tally.txt` the engine's counts | 10 min | 0.4 GB more from Apple's server, once; about 3 GB more of disk |
| `screen` | 10.15.7's recovery starts as it would on a Mac, with 4 processors and a plain screen. A picture of that screen every 5 s in `results/screen/`; nothing shows on the Mac itself | 2 min | The same, and the Mac's two SMC values in the file `~/smc-keys` (`KEYS=` names another) where the VMM can't read them itself |

- **Changes:** nothing on the Mac. What it writes is in `results/` and `apple/` beside it; delete the folder to be rid of all. `VERSION=10.13.6 ./run.sh apple` takes another release (10.13.6, 10.14.6 or 10.15.7).
- **The network of `agent`:** it ends in `gvproxy`, a program beside the VMM that talks to it over a socket in the temporary folder. It gives the VM its address and answers one name from its own table (`guest/net.yaml`), opens no port on the Mac and refuses the Mac's own networks. Other names need the Mac's name servers, which a sandbox may refuse.
- **Apple's copy protection:** the driver that asks the SMC stays as it is in every start. The VM gives it the two values of this Mac's own SMC, from there or from the file that `smc-keys` wrote, and shows or logs them nowhere. Without them macOS up to 10.15 stops with "DSMOS: SMC read error" once that driver is loaded, and the step says so.
- **When a start stands still:** it's ended after its time, and the last lines of its file say where each processor was, with its callers' addresses.
- **Where to stop:** if `devices` or `mavericks` never gets to its end, the later steps have nothing to say.
- **Which macOS first, and why:** 10.15.7. Its recovery comes from a server that needs no question to Apple's recovery service, its kernel needs no AVX, and it is the last release whose kernel and drivers are one file. 10.9.5 is next.

Made by `.github/workflows/intel-second-try.yml` (the VMM, `recovery` and `speed`), [`programs.sh`](programs.sh) on Linux (`agent`, `gvproxy`, `payload` and the guest's programs) and `intel-guests.yml` (the kernels). `licences` has the engine's licence (MIT, nfzerox), gvproxy's with its modules' and the kernels'; the kernels are Apple's public source under the APSL 2.0 with our replacements for what isn't public.
