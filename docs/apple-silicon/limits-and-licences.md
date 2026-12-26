# The two-guest limit, Apple's licences, and what macOS 26/27 changed in Virtualization

Read 2026-12-24. **[V]** = read in the cited source. **[I]** = inferred. Not legal advice. Ways round the limit were
deliberately not collected.

How the sources were read: Apple's PDFs and forum pages came through WebFetch, which returns quoted extracts, not the
full file; the shell can't reach apple.com. Quotes below are as extracted: check them against the PDF before relying
on the exact wording. Forum pages mostly showed no dates.

URLs
- SLA26: https://www.apple.com/legal/sla/docs/macOSTahoe.pdf (EA1955, 07/11/2025)
- SLA27: https://www.apple.com/legal/sla/docs/macOSGoldenGate.pdf (EA2005, 07/11/2026)
- XSLA: https://www.apple.com/legal/sla/docs/xcode.pdf (EA2002, 06/08/2026)

## 1. Where the limit is enforced

- **[V]** `VZError.virtualMachineLimitExceeded` (macOS 12+): "the system exceeded the limit on the number of running
  virtual machines." The page gives no number and no guest type.
  https://developer.apple.com/documentation/virtualization/vzerror/virtualmachinelimitexceeded.md
- **[V]** It counts macOS guests only. Apple DTS (Quinn), prefixed "My understanding is that": "Virtualization enforces
  this cap for Mac VMs (`VZMacPlatformConfiguration`). But has no fixed cap for Linux VMs (`VZGenericPlatformConfiguration`)."
  Two Mac VMs plus any number of Linux VMs is fine. https://developer.apple.com/forums/thread/845455
- **[V]** The third start fails with VZErrorDomain code 6, "The maximum supported number of active virtual machines has
  been reached." (Eclectic Light, 2022) https://eclecticlight.co/2022/08/04/virtualisation-on-apple-silicon-macs-8-how-apple-limits-vms/
- **[V]** An Apple engineer gives the licence as the reason: "The limit of 2 virtual Macs is part of the macOS End-User
  License Agreement." https://developer.apple.com/forums/thread/729580
- **[V, developer's report, not Apple's words]** The count is kept outside the app: a developer names the counter
  `hv_apple_isa_vm_quota` and says it survives until the host reboots. Apple's reply doesn't dispute the name but doesn't
  confirm it either. https://developer.apple.com/forums/thread/830119
- **[I]** So the count is kernel-side and the framework reports it. From that report only; no Apple document says it.
- **Hypervisor.framework:** Apple's framework page states one VM per process and no per-host number **[V]**
  https://developer.apple.com/documentation/hypervisor.md . Eclectic Light says it "doesn't and can't impose limits"
  **[V that they say it; one author, 2022]**. No Apple statement on a macOS guest run directly on it was found. The
  licence counts copies of macOS "within virtual operating system environments", whatever runs them **[I from 2B(iii)]**,
  so two stays the number for our own monitor as well.
- **Bug that matters for ephemeral runners [V]:** on macOS 26.5 (M4 Max) the counter wasn't decremented after a guest
  shut itself down, so later starts fail with `virtualMachineLimitExceeded` although nothing is running, until the host
  reboots. A CI user reports the same after `tart stop`. Apple filed FB22967193 and later said it was "having problems
  reproducing" it. An earlier thread reports it from macOS 26.0 and 26.1 (https://developer.apple.com/forums/thread/809815).
  No fix is listed in the 26.4, 26.5, 26.6, 27, 27.2, 27.3 or 27.4 beta release notes (26.7.x has no page in Apple's index).
- **[V]** No change at WWDC26: "WWDC did not bring any announcements about this"; "The relevant folks are very aware of
  the general demand." https://developer.apple.com/forums/thread/830383
- **[V]** macOS guests can't nest VMs; DTS calls it an intentional current limitation.
  https://developer.apple.com/forums/thread/827663

## 2. macOS and Xcode licences

### Virtual copies, 2B(iii)
- **[V] SLA26:** "to install, use and run up to two (2) additional copies" ... "within virtual operating system
  environments on each Apple-branded computer" [you own or control that is already running the Apple Software], for "(a)
  software development", "(b) testing during software development", "(c) using macOS Server", "(d) personal,
  non-commercial use".
- **[V] SLA27 is new here:** the clause now opens "except as otherwise provided in writing, signed, or issued by an
  authorized representative of Apple,". SLA26 doesn't have those words. The number and the purposes are the same. DTS
  couldn't name a channel for asking (thread 845455).
- **[V]** Both: the grant "does not permit you to use the virtualized copies or instances of the Apple Software" ... "in
  connection with service bureau, time-sharing, terminal sharing, relay service or other similar types of
  services" (last words read in 27; the 26 extract stopped at "relay service"), except as section 3 allows.
- **[V] SLA26 2B:** "Except as expressly permitted in this Section 2B, you may not use the Apple Software to run any Apple
  operating system software, including iOS, iPadOS, watchOS or tvOS, in virtual operating system environments".
- **[I]** Building and testing our own software in two guests on a Mac we own fits (a) and (b). Selling or lending runner
  time to others looks like service bureau use unless it meets section 3.

### Leasing, section 3 (both versions)
- **[V]** For "Permitted Developer Services", which "means continuous integration services, including but not limited to
  software development,". "each lease period must be for a minimum period of twenty-four (24) consecutive hours"; "the
  End User Lessee must have sole and exclusive use and control"; Apple needs "advance notice"
  (https://developer.apple.com/contact/macos-license/).
- **[V] 3D:** "either a Lessor or a Lessee (but not both) may install, use and run additional copies"; "a Lessor may only
  virtualize a single instance or copy of the Apple Software as a provisioning tool".

### Hardware, copying, redistribution
- **[V] 2J (both):** not "on any non-Apple-branded computer"; not "rent, lease, lend, sell, redistribute or sublicense
  the Apple Software".
- **[V] 2K:** one backup copy, for backup only; Boot ROM code and firmware excluded.
- **[I] Conflict with the public GHCR plan:** an image that contains macOS files is a redistributed copy, so pushing one
  to a public registry goes against 2J on its face. A manifest, scripts and our own binaries, with macOS fetched from
  Apple on the user's Mac, avoids it.

### Modifying macOS (trimmed system volume, patched kernel)
- **[V] 2N (both):** may not "decompile, reverse engineer, disassemble, attempt to derive the source code" ... "decrypt,
  modify, or create derivative works of the Apple Software", except where law or open-source terms allow. SLA27 adds
  "training data" to the reverse-engineering list.
- **[V] 2M (SLA27 extract):** "You may modify or replace only these Open-Sourced Components", with the result "used, in
  place of the unmodified Apple Software," "on Apple-branded computers you own or control," each with "a properly licensed
  copy". No support, and 4B: "You may not transfer any Apple Software that has been modified or replaced under Section 2M".
- **[I]** Replacing the kernel with one built from Apple's published XNU source is the case 2M describes. Deleting or
  patching closed files on the system volume, or binary-patching Apple's kernelcache, isn't. Turning services off through
  settings Apple ships (`launchctl disable`, `csrutil`) is configuration, not clearly modification. A judgement for the
  owner, not settled by the text.

### recoveryOS and IPSW
- **[V]** No clause names Recovery or IPSW. 1A counts "system files, or system restore software provided by Apple for your
  Apple-branded computer" as Apple Software, and the text covers Boot ROM code too. 4C limits copies supplied for
  "promotional, evaluation, diagnostic or restorative purposes" to those purposes.
- **[I]** So recoveryOS in a VM falls under the same terms and most likely counts as one of the two copies. Whether using
  it as a CI system exceeds "restorative purposes" is unclear.

### Xcode and SDKs (XSLA)
- **[V]** "AUTHORIZED ONLY FOR EXECUTION ON AN APPLE-BRANDED PRODUCT RUNNING MACOS." 2.2.A: "Install a reasonable number of
  copies of the Apple Software on Apple-branded computers", "to be used internally by You or Your Authorized Developers
  only".
- **[V]** 2.7: not "rent, lease, lend, upload to or host on any website or server"; the usual ban on reverse engineering.
- **[V, by extract]** No mention of virtual machines or continuous integration.
- **[I]** Xcode in our own guests is fine if they run macOS; Xcode inside a public image is not.

## 3. KDK, XNU, and the PCC research VM

- **KDK licence: not read.** It sits inside the KDK package or behind sign-in. What governs developer-site downloads in
  general, the Apple Developer Agreement (LYL207, 2025-03-18) **[V]**: "you shall not modify, translate, reproduce,
  distribute, or create derivative works of the Content" (section 7, unless Apple expressly permits); no reverse
  engineering (section 3).
  https://developer.apple.com/support/downloads/terms/apple-developer-agreement/Apple-Developer-Agreement-20250318-English.pdf
  **[I]** Don't put KDK files, or a kernel collection holding them, in our repo, releases or images. A copy hosted by
  someone else (Dortania) doesn't come with redistribution rights from Apple.
- **XNU, APSL [V]:** 2.1 lets us use and internally distribute unmodified code; 2.2 lets us modify and "Externally Deploy
  Your Modifications and Covered Code, for commercial or non-commercial purposes", with source published for what we
  deploy. Section 10 grants no use of Apple's names.
  https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/APPLE_LICENSE
  **[I]** We may publish our own XNU build with its source. That doesn't cover the closed kexts it needs to run macOS.
- **PCC Virtual Research Environment [V]** (https://security.apple.com/documentation/private-cloud-compute/vresetup):
  - `csrutil allow-research-guests enable`, run in recoveryOS, configures the Mac "to run security research virtual
    machines. This allows additional access to hardware features, which in turn might expose additional attack surface."
    Check with `csrutil allow-research-guests status`. The setup steps don't ask for SIP to be turned off.
  - Needs Apple silicon, 16 GB, macOS 15.1+. Tool: `/System/Library/SecurityResearch/usr/bin/pccvre`.
  - Licence accepted as root. "You can use the Private Cloud Compute Virtual Research Environment and its tooling only for
    research as outlined in the license agreement. **Commercial use is not permitted.**"
  - It can "Boot custom SPTM, TXM, and kernel cache firmware", but it boots PCC software, not macOS.
    https://security.apple.com/documentation/private-cloud-compute/virtualresearchenvironment
- **[V]** In XNU it is its own SIP bit, `CSR_ALLOW_RESEARCH_GUESTS (1 << 12)`; it is in `CSR_VALID_FLAGS` but not in
  `CSR_DISABLE_FLAGS`. https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/sys/csr.h
  **[I]** So plain `csrutil disable` doesn't turn it on.
- **Entitlements [V, third-party project]:** a tool that reuses this route signs itself with
  `com.apple.private.virtualization` and `com.apple.private.virtualization.security-research`, and lists SIP disabled as a
  requirement (https://github.com/Lakr233/vphone-cli/issues/259). **[I]** Apple's own tools carry them by signature, which
  is why `pccvre` needs only the research-guests switch. Apple's source for this (`vrevm`) couldn't be fetched, so this
  isn't confirmed from Apple's side.
- **[V]** Apple's PCC source licence: "for the sole purpose of verifying the security and privacy characteristics of Apple
  Private Cloud Compute", "ninety (90) days", no redistribution. https://github.com/apple/security-pcc/blob/main/LICENSE
- **[I]** The VRE route is closed for CI runners by its licence, apart from the host security downgrade.

## 4. What macOS 26 and 27 changed

WWDC26 session 224, https://developer.apple.com/videos/play/wwdc2026/224/ (full transcript read). Release notes read: 26,
26.4, 26.5, 26.6, 27, 27.2, 27.3, 27.4 beta. 26.1 to 26.3 not read.

**Nothing in them speeds up a macOS guest's boot.** No custom kernel, boot arguments, ramdisk or direct boot for macOS
guests; no containers for macOS ("container machine", session 389, is Linux only). `VZMacOSBootLoader` still has only
`init()` **[V]**.

| New | Names | Helps us? |
|---|---|---|
| Guest provisioning (27 guest needed; host API is 27.0+) | `VZMacGuestProvisioningOptions` (`fullName`, `username`, `password`, `logsInAutomatically`, `enablesRemoteLogin`), `VZGuestProvisioningOptions.validate()`, `VZMacOSVirtualMachineStartOptions.setGuestProvisioning(_:)`, `guestProvisioningOptions` | Image build only: skips Setup Assistant and turns on SSH. Evaluated "on the first boot after restore" only; older guests ignore it |
| DiskImageKit (27) | `DiskImage`, `.appending(_:)`, `.asifLayer(url:type:)` with `.cache`/`.overlay`, `VZDiskImageStorageDeviceAttachment(diskImage:cachingMode:synchronizationMode:)` | Instant per-job overlay over a shared read-only base. "shallow stacks perform better"; the auxiliary storage file must still be copied per VM |
| ASIF (26) | `diskutil image create blank --format ASIF` | Smaller images to move; no boot claim |
| vmnet topologies (26), loopback port forwarding (27) | `vmnet_network_configuration_create`, `vmnet_network_create`, `vmnet_network_copy_serialization`, `VZVmnetNetworkDeviceAttachment(network:)` | Fixed addressing and port forwards for a control channel |
| Custom Virtio devices (27) | `VZCustomVirtioDeviceConfiguration`, `VZCustomVirtioDevice`, `VZVirtioQueue`, `VZGuestMemoryMapping`, `VZVirtioSharedMemoryRegion`, `customVirtioDevices` | Documented for Linux guests; a macOS guest would need its own driver |
| USB passthrough (27) | AccessoryAccess, `VZUSBPassthroughDevice` | No |
| `VZVirtualMachine.queue` (26), `VZVirtualMachineConfiguration.label` | | Minor (`label`'s first version not checked) |
| Hypervisor (26) | `hv_vm_config_set_ipa_granule`, 4 KB granule | For our own monitor only |

All **[V]** from the session, https://developer.apple.com/documentation/diskimagekit.md, and the Virtualization symbol
pages; the "Helps us?" column is **[I]**.

### Fixes and bugs that touch us
- **[V] Guest firmware that hides memory:** updating a guest to 15.8.1 writes `mBoot-20457.1.29` into the VM's auxiliary
  storage, and the guest can then use only about **1.75 GB** of RAM. Reported fixed in 15.8.2 and still present in
  26.7.1. Apple ties it to FB24791716, which DTS calls fixed in "27.2 and the related 26.6.2 and friends" (that is about
  the black-screen symptom). Nothing found names 26.7.2. https://developer.apple.com/forums/thread/850891 ,
  https://developer.apple.com/forums/thread/852247 , https://developer.apple.com/forums/thread/847322
- **[V]** 26.4: "new macOS Tahoe virtual machine installations may boot to a black screen" on some hardware, fixed.
- **[V]** 27.3 "mBoot": only one core was available when booting Linux or another third-party OS from a custom raw boot
  object on M5 Pro/Max/Ultra, fixed. This is about booting the Mac itself, not a VM.
- **[V]** Installing a macOS 27 guest from an IPSW failed on 26.x hosts; the OS-side fix is in 26.6 beta 3 (25G5052e).
  https://developer.apple.com/forums/thread/830118
- **[V]** 27.0: Macs in Reduced Security mode might have been unable to disable SIP or allow kexts; fixed.

## Open questions only a test on a Mac can answer
- Does the stale VM counter still happen on macOS 26.7.2 after many start/stop cycles, and does a host-side `stop()`
  behave differently from a shutdown inside the guest?
- Which firmware does a guest freshly restored from the 26.7.2 IPSW get, and how much memory does it really see
  (`sysctl hw.memsize` against `vm_stat`)?
- Does a guest booted into Recovery (`startUpFromMacOSRecovery`) count towards the two? Expected yes [I].
- Is a macOS guest slower to boot from a DiskImageKit stack or ASIF than from a raw APFS clone?
- Text of the KDK licence (open the package) and of `pccvre license`.

## What this means for boot time
- macOS 27 offers no supported shortcut. Gains have to come from what runs inside the guest and from our own monitor.
- Provisioning and overlays cut image build and per-job preparation, not boot. Both need a macOS 27 host; the test
  machine is on 26.7.2, where an APFS clone does the overlay's job.
- Plan for at most two macOS guests per Mac, kept-ready spares included.
- The runner should treat `virtualMachineLimitExceeded` with nothing running as "host needs a reboot", not retry forever.
- Check guest memory before measuring: a guest limited to 1.75 GB would swap and spoil the timings.

## What the boot test adds
- Apple's recovery system for virtual machines is encrypted. The key comes from Apple's public key service, which the file's own
  header names, and macOS's `aea` tool decrypts it. Each Mac fetches both for itself; neither is in our repository, releases or logs.
- The network switch is gvproxy 0.9.1 as its makers publish it (Apache-2.0). The licences of its parts are in
  [`guest/gvproxy-licenses.txt`](../../arm64-boot-test/guest/gvproxy-licenses.txt) and go with the app.
