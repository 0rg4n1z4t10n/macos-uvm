# macOS Boot Test

Starts Apple's own virtual machine kernel in a small monitor on Hypervisor.framework, with no Apple firmware in between,
and times each stage up to the first program. It answers one question: how fast can macOS reach its first program on this
Mac? Why this route: [docs/apple-silicon-boot.md](../docs/apple-silicon-boot.md).

It doesn't install or start a full macOS. The kernel's only disk is the small restore RAM disk from Apple's macOS restore image.

## What it does on the Mac

- **Downloads:** the kernel, device tree, RAM disk and trust cache, read out of Apple's restore image. About 335 MB for macOS 27.3.1. The app shows this list before it downloads anything.
- **Disk:** About 470 MB in `~/Library/Caches/macos-uvm-boot-test`. **Remove Files** deletes it.
- **Time:** a few minutes after the download, and at most 12. Each boot has its own time limit, so a guest that hangs is stopped.
- **Permissions:** none. It needs only the public `com.apple.security.hypervisor` entitlement.
- **Report:** chip, macOS version, memory size, timings and the guest kernel's log. A copy stays in the same folder as `report.txt`.

## Signing

The app is signed ad hoc. To sign it with a Developer ID, sign the helper first and keep its entitlement:

```sh
codesign -f -s "Developer ID Application: …" --options runtime --timestamp \
  --entitlements app/entitlements.plist "macOS Boot Test.app/Contents/Helpers/uvm-boot-test"
codesign -f -s "Developer ID Application: …" --options runtime --timestamp "macOS Boot Test.app"
```

## Kernel changes, in memory only

From macOS 14 the kernel asks the hypervisor for its pointer-authentication keys. The public framework refuses, and the kernel
then waits forever. There are about 19 such calls. The test changes them in the guest's memory, never in a file:

- **Default:** each call becomes one that our monitor answers. The keys for return addresses (B) then differ per process, as macOS
  expects. The other keys (A) stay shared by all processes, because the public framework can't separate user keys from the kernel's.
- **`--shared-keys`:** the wait after each call is removed, and all keys stay the same for every process.

The report times both. If the default doesn't reach the first program, the report tries `--shared-keys` as well.

## Parts

- `src/loader.c`, `src/dt.c`: unpack and place the kernel, trust cache, device tree, boot arguments and RAM disk.
- `src/vmm.c`: the monitor. `src/probe.c`: what this Mac's hypervisor allows. `src/fetch.m`: the download.
- `rig/`: starts the same loaded memory under QEMU's emulation on a hosted Mac, which has no hypervisor for guests.
