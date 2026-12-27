# The first try of Intel code on Apple silicon

What has to be known on a real Mac before the engine of [intel-guests.md](../../docs/apple-silicon/intel-guests.md) is worth building on. GitHub's Apple silicon Macs are VMs without a hypervisor for guests, so they only build it.

`./run.sh` runs all steps, `./run.sh bits jobs` only those. It prints to the terminal and writes, downloads and changes nothing. Each part has a time limit.

| Step | What it runs | What it answers |
|---|---|---|
| `engine` | The test kernels of Hybrid Hypervisor on 1 and 4 processors | Does the engine run on this processor? The kernels print each check and end with exit code 0 when all pass |
| `bits` | A VM without a system, `BITS` lines | Which of `EnTSO`, `EnAPFLG`, `EnAFP` and `EnPRSV` may a VM set, and do Intel's two extra flags survive an exception? |
| `jobs` | Nine small jobs natively, under Rosetta and in the engine, and code that is new to the translator, `JOB` lines in ns | How far is the engine from Rosetta and from native code? |
| `stops` | A program of ours that stops at a refused instruction and goes on, `STOPS` lines | Would a monitor around Rosetta be fast enough? Under 5 µs a stop it could be |
| `names` | The names in Virtualization that belong to its private processor emulator, and that framework's public check of such a setting, `NAMES` lines. No VM starts | What does the private setting take? |

`engine` and `bits` carry the public entitlement `com.apple.security.hypervisor` and nothing else. `build.sh OUT` makes the folder on a Mac with Xcode; the workflow `intel-first-try.yml` runs it.

The engine and its test kernels are [Hybrid Hypervisor](https://github.com/nfzerox/virtualintelmaconapplesilicon) by Sam Henri Gold, MIT (`LICENSE.engine` in the built folder), downloaded at one commit and built unchanged.
