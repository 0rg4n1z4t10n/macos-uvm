# Where macOS VMs can run: CI hosts and Intel Macs

Research date: 2026-12-23. **[V]** = read in the cited source. **[I]** = our inference.

## 1. Free CI that can boot a macOS VM

**Bottom line:** no hosted CI service, free or paid, lets a job boot a macOS guest on Apple Silicon. Every one of them
already runs the job inside a macOS VM, and Apple does not support nested virtualization for macOS guests, by design
[V, Apple forum 827663]. A macOS VM only boots on a bare-metal Mac: the owner's own, a donated one, or a rented one.

| Service | Free? | Hardware | Job runs in | Can boot a macOS VM? | GitHub Actions? | Source |
|---|---|---|---|---|---|---|
| GitHub-hosted arm64 | Yes on public repos | M1 | VM | No: "Nested-virtualization is not supported" [V]; `kern.hv_support` missing [V] | Native | [docs](https://docs.github.com/en/actions/reference/runners/github-hosted-runners), [#9460](https://github.com/actions/runner-images/issues/9460) |
| GitHub-hosted Intel (`macos-15-intel`) | Yes on public repos | Intel | VM | Not with Virtualization.framework (Apple Silicon only); QEMU with hvf works there [V, #9460] | Native | see below |
| GitHub larger runners | No ($0.102/min) | M2 Pro | VM | No [I] | Native | [pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing) |
| Xcode Cloud | 25 h/month with the developer program | not documented | VM [I] | No: scripts only via `ci_scripts`, no `sudo` [V] | No | [Apple](https://developer.apple.com/documentation/xcode/writing-custom-build-scripts.md) |
| CircleCI | 30,000 credits/month (≈150 min on m4pro.medium) | M4 Pro | VM [V] | No, nested virtualization unsupported [V] | No | [CircleCI](https://support.circleci.com/en/articles/15091292-can-i-use-docker-within-the-macos-executor) |
| Codemagic | 250 min/month, personal accounts | M2/M4 | not stated | No [V] | No | [Codemagic](https://docs.codemagic.io/billing/pricing/) |
| Bitrise Hobby | 500 min/month | M2 Pro-M5 Pro | VM [V] | No | Paid only | [Bitrise](https://bitrise.io/hobby-plan) |
| Namespace | OSS program sponsors compute incl. macOS [V] | M4 Pro/M5 Max | not documented | very likely no [I] | Yes | [Namespace OSS](https://namespace.so/opensource) |
| Blacksmith | free minutes, macOS unclear | M4 | VM on Virtualization.framework [V] | No [I] | Yes | [Blacksmith](https://www.blacksmith.sh/blog/how-we-shipped-mac-runners-in-3-weeks) |
| WarpBuild, Depot, FlyCI, Buildkite | paid / not free for macOS | Apple Silicon | VM [V for Depot, Buildkite] | No (WarpBuild and FlyCI say so [V]) | Yes (not Buildkite) | [WarpBuild](https://warpbuild.com/products/ci/macos-runners) |
| Cirrus CI / Cirrus Runners | CI shut down 2026-06-01; Runners closed to new customers [V] | — | — | — | — | [Cirrus Labs](https://cirruslabs.org/) |
| GitLab.com, Azure Pipelines, Travis, AppVeyor, App Center | not free for macOS, retired, or dropped macOS [V] | — | VM | No | No | [GitLab](https://docs.gitlab.com/ci/runners/hosted_runners/macos/) |
| **MacStadium open-source program** | Free Apple Silicon Mac mini for eligible projects; **closed, waitlist** [V] | Apple Silicon | bare metal (2021 post) | Yes [I] | Self-hosted runner | [MacStadium OSS](https://www.macstadium.com/company/opensource) |
| **AWS EC2 Mac** | Paid ($0.878/h mac2-m2, 24 h minimum ≈ $21); AWS open-source credits by application [V] | M1-M4 Pro, Intel mac1 | **bare metal** [V] | **Yes**, Virtualization.framework guests confirmed [V] | Self-hosted runner | [AWS blog](https://aws.amazon.com/blogs/architecture/ai-coding-agents-on-amazon-ec2-mac-how-cognition-scales-devin-for-macos/), [credits](https://aws.amazon.com/blogs/opensource/aws-cloud-credits-for-open-source-projects-affirming-our-commitment) |
| **Scaleway** | Paid (M1 €0.11/h, 24 h minimum ≈ €2.64) | M1-M4 Pro | dedicated Mac mini [V] | **Yes**, their docs run a Tart guest [V] | Self-hosted, or their "Mac mini runners" | [pricing](https://scaleway.com/en/pricing/apple-silicon), [Tart tutorial](https://www.scaleway.com/en/docs/tutorials/run-manage-linux-vm-on-apple-silicon-tart/) |
| Flow Swiss | Paid (from CHF 0.27/h, 24 h minimum) | Intel + Apple Silicon | bare metal [V] | Yes [I] | Self-hosted | [Flow](https://doc.flow.swiss/platform/pricing/mac-bare-metal) |

### Ranked: free and able to boot a macOS VM

1. **The owner's own Mac as a self-hosted runner** (current plan). The only free option that works today.
2. **MacStadium open-source program.** Free bare-metal Mac mini, but the program is closed (waitlist) and needs at
   least 3 months of regular releases, so late March 2027 at the earliest [I].
3. **AWS open-source credits spent on EC2 Mac.** Bare metal, confirmed to run VZ guests, but credits are discretionary,
   not issued in December, and each allocation bills 24 h. A workflow could allocate and release the host by API.
- Cheapest paid fallback (needs the owner's decision and payment details): Scaleway M1 at about €2.64 per 24 h lease.
- Free VM-based minutes (CircleCI, Namespace OSS, Blacksmith) are fine for building and unit-testing `uvm` itself, not
  for booting guests.

## 2. Intel hosts and x86_64 guests

### Facts

- **Virtualization.framework cannot boot macOS guests on Intel.** `VZMacOSBootLoader` runs macOS on Apple Silicon
  only [V, Apple docs]. On Intel, VZ runs Linux guests only.
- **macOS 26 Tahoe is the last macOS for Intel Macs**; macOS 27 is Apple Silicon only [V, Apple at WWDC25, reported by
  The Register, Tom's Hardware, 9to5Mac]. So x86_64 guests top out at macOS 26 and whatever Xcode still runs on it.
- **GitHub's Intel runners:** `macos-15-intel` is "the last available x86_64 image from Actions", available until
  August 2027, after which x86_64 is unsupported on GitHub Actions [V, GitHub deprecation notice quoted in
  runner-images issue 13008]. QEMU with `-accel hvf` works on Intel macOS runners where it fails on arm64 [V,
  runner-images issue 9460], so nested VT-x is exposed there. The VM tool thread is testing what that allows.
- **Hypervisors for macOS guests on Intel Macs:**
  - QEMU with `-accel hvf` (Hypervisor.framework) and OpenCore as firmware, the OSX-KVM / Docker-OSX approach; OSX-KVM
    supports guests up to macOS 26 [V]. QEMU has no Apple firmware, so OpenCore stands in for it and the Apple SMC key
    must be supplied; the project leaves the EULA question to the user [V].
  - VMware Fusion Pro: free for all users including commercial since March 2025 [V], runs on Intel and Apple Silicon
    hosts, and supports macOS guests on Intel Macs with its own Apple-compatible firmware [I, long-standing feature;
    not stated in the FAQ]. Scriptable with `vmrun`, but closed-source and not embeddable.
  - Parallels Desktop and Anka also ran macOS guests on Intel; Anka's Intel product used Hypervisor.framework [I].
- **Licence:** the macOS licence allows up to two additional virtual copies on Apple-branded hardware, which covers
  Intel Macs and GitHub's Intel Mac runners [V for the clause, forum 845455]. OpenCore itself is legal software; the
  question is only where it runs [I].
- **Boot time:** no published numbers for x86 macOS guests under QEMU/hvf or Fusion were found. Expect the same order as
  Apple Silicon stock guests (tens of seconds) [I].
- **One real advantage on Intel:** with OpenCore the firmware is ours, so boot-args, a custom or prelinked kernel
  cache, kext injection and skipping boot stages are all possible, which Apple Silicon guests forbid [I]. That makes a
  trimmed x86 guest potentially easier to make fast.

### Recommendation

- Make the VM layer a backend interface: **`vz`** (Apple Silicon hosts, arm64 macOS guests, current code) and **`hvf`**
  (Intel hosts, x86_64 macOS guests up to macOS 26, QEMU with hvf and OpenCore, QEMU shipped as a prebuilt binary in
  the PKG). Same CLI, manifest, agent protocol (QEMU's virtio-vsock needs Linux vhost, and x86 macOS guest drivers for virtio
  sockets or consoles are unverified, so on Intel the agent should listen on TCP reached through a QEMU port forward
  [I]) and OCI format, with `platform.architecture: amd64` and
  the OpenCore image as an extra layer.
- Treat Intel as time-limited: macOS 26 is the last Intel guest, GitHub drops Intel runners in August 2027, and Apple
  ends Intel security updates afterwards. Worth it for testing the `hvf` backend in CI on `macos-15-intel` while it
  lasts, and for anyone still running Intel Macs.
- the owner's call: whether Intel support is worth the second backend, given the end dates above.

## Sources

- Apple forum 827663 (no nested virtualization for macOS guests): https://developer.apple.com/forums/thread/827663
- Apple, VZMacOSBootLoader: https://developer.apple.com/documentation/virtualization/vzmacosbootloader.md
- GitHub-hosted runners: https://docs.github.com/en/actions/reference/runners/github-hosted-runners
- runner-images issues 9460, 9254, 13008: https://github.com/actions/runner-images/issues/9460 , https://github.com/actions/runner-images/issues/9254 , https://github.com/actions/runner-images/issues/13008
- OSX-KVM: https://github.com/kholia/OSX-KVM
- VMware desktop hypervisor FAQ: https://www.vmware.com/docs/desktop-hypervisor-faqs
- macOS 26 last Intel release: https://www.tomshardware.com/software/macos/macos-tahoe-is-the-last-release-for-intel-macs-apple-silicon-exclusivity-will-mark-end-of-hackintoshes
- Vendor pages linked in the table above.
