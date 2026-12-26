# Runners on Apple silicon: plan

What the Intel runner path needs before Pedro's Apple silicon Mac can run jobs in VMs. Sizes are guesses.
The arm64 boot itself is the Apple silicon thread's (docs/apple-silicon/ on claude/apple-silicon-boot-wmwqgu): a recovery 27.3.1
base with our process 1, agent, network (gvproxy), layers, first command in about 0.2 s, measured only on Pedro's M5 Max.

1. **uvm on arm64** (uvm tool and Apple silicon threads, large): arm64 parts in the PKG (`uvm-start`, guest programs), `from: recovery`
   building on the arm64 base, `services: [runner]` and a writable layer clone there, multi-arch image manifests.
2. **The runner layer for arm64** (this thread, small, checkable on Linux): `layer.sh` picks `osx-arm64` (runner archive and SHA-256,
   the .NET runtime pack's version, Node from the runner's externals), `tools-layer.sh` takes `darwin-arm64` Node. One recipe for both
   machines, the architecture from the build VM.
3. **What the guest must allow** (one test build for Pedro's Mac, small): GitHub's runner and Node are Developer ID signed arm64e/arm64.
   On Intel they run with `amfi_get_out_of_my_way=1`; on arm64 the start with all protection on still fails, so check under the mode the
   boot test uses: `Runner.Listener --version`, Node twice, then `config.sh` with a made-up token after the switch to launchd with
   securityd, trustd and dirhelper (GitHub's 404 means TLS works). If those three are missing from the arm64 base, the service layer
   needs them.
4. **The image** (small once 1 to 3 hold): examples/runner-recovery and -node built for arm64 and pushed next to the Intel ones under one tag.
5. **Pedro's Mac** (small, his go first): uvm-runner is universal already; a pool with labels self-hosted, macOS, ARM64, at most two VMs
   (macOS's licence allows two more copies per Mac), a GitHub App as its credential, the LaunchAgent. Nothing is registered there before he says so.

Testing: GitHub's Apple silicon Macs can't start VMs, so every VM test of 3 to 5 runs on Pedro's Mac from an Actions artifact (he tests
when he can; nothing waits on him), and builds and unit tests run on Linux and GitHub's Macs.
