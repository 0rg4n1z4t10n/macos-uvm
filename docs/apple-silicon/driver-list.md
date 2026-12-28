# A shorter list of drivers for the fast start

Apple's kernel carries a description of each of its drivers as text (`__PRELINK_INFO`): 2.1 MB in macOS 12.0.1, 3.3 MB in 27.3.1. It reads all of it at each start. On the
owner's M5 Max that is most of a block of 36 to 37 ms, out of about 141 to the first command. The time follows from the profiles and Apple's source. The log says nothing inside the block.

The fast start can use a list of 0.5 to 0.7 MB. **It is the usual way since boot test 0.0.31.** On the owner's M5 Max, on mains power, 20 starts each way in turns: the first command after 105.9 ms in place of 128.7, sooner in 20 of 20 pairs (104.5 to 109.5 against 126.6 to 133.5). The same apps of recovery open.

| | Fast start | Compatible start |
|---|---|---|
| List | ours, with `DRIVER_LIST=short` | Apple's, always |
| How | `kernel-list-NAME.raw` is mapped over the list in the placed kernel | that file isn't opened |
| Turn it on or off | `DRIVER_LIST=short` or `apple` for `uvm-start`, `+short-list` or `+apple-list` in the boot test's arguments. `UVM_VMM_SECURE=1` means `apple` | |

`SHORT_LIST` in `src/image.m` is the default for both.

## One file for all VMs

- **Made once,** by `prepare_kernel`, from the same Mac's own copy of Apple's kernel. It holds the pages of the list and nothing else. It never leaves that Mac.
- **No file per setting.** A VM's own values (machine ID, random seed, device tree, arguments, trust cache) lie outside the kernel and are written at each start, which takes about 0.5 ms.
- **The changes in [loader.md](loader.md) aren't in it.** The key calls, the root check, the key store, Image4's wait and the halt are changed in the VM's private copy after the mapping, and none of
  them lies in the list. So no setting changes the file's content.
- **Its name** is a hash of the kernel's header, which has the kernel's UUID and each driver's name, place and size, and of `LIST_CODE`, a checksum of all the code that shortens. `build.sh` works that out, so
  nobody has to remember a number. The file repeats both at its end, and a start compares them. If anything differs, it says so and Apple's list is used.
- **No VM can change it.** It is read-only, opened for reading, and mapped privately: what a VM writes goes to its own copy of the page.

`test/test_shorten.c` checks this: 28 VMs with 1 to 8 processors, 1 to 3 GB, five sets of arguments, system protection on and off and different addresses, four in turns and 24 at once. Each VM's whole used
memory equals that of a VM whose list was shortened in its own copy, without the file. Then each VM overwrites its list and header, and the files stay the same. A changed header, other
code, a short or a damaged file lead back to Apple's list. It passes with the kernels and device trees of all 69 builds from macOS 12.0.1 to 27.3.1 that Apple still serves for a VM (run 52020222586, on Linux).

What it can't show on Linux is that Apple's kernel starts with this list. That takes a Mac: `rig/measure-list.sh`.

## What stays out, and why no VM needs it

The device tree that Apple makes for its own virtual Mac has no USB controller, no Bluetooth chip and no keyboard in any of the 69 builds. Only names of settings in it speak of USB or Bluetooth.

All drivers stay. Only descriptions go, by which a driver starts when its device appears. The same rules fit each version: 319 to 706 of 652 to 1,172 descriptions go.

| Descriptions | Why they can't be needed here | Turn it off if |
|---|---|---|
| That wait for something of USB: `IOUSB...`, `AppleUSB...`, `AppleEmbeddedUSB...`, `com_apple_driver_AppleUSB...` | A USB device appears only behind a controller. Our monitor has none, and gives the VM disks, network and vsock as PCI devices. Keys and clicks go through our program in the guest | a VM gets a USB controller or a USB device is passed on to it |
| That wait for something of Bluetooth: `IOBluetooth...`, `AppleBluetooth...` | They wait for a Bluetooth chip or for a device connected to one. The VM has no such chip | a VM gets a Bluetooth chip |
| All of `AppleBluetooth...` drivers | Apple's Bluetooth keyboards, mice, trackpads and remotes, by their maker's and model numbers | as above |
| All of `AppleTopCase...` and `AppleUSBTopCaseDriver` | The keyboards and trackpads built into Apple's laptops, and Apple's own external ones, by model numbers. Half of 27.3.1's list is one of them, `AppleTopCaseDriverV2`: up to 211 descriptions with tables for the trackpad's speed | such a keyboard is passed on to a VM as itself |

**The general keyboard, mouse, trackpad and game controller drivers stay** (`AppleHIDKeyboard`, `IOHIDEventDriver`, `AppleMultitouchDriver` and others), so windows keep their input whatever device it comes from.

These could go too but stay, because they are small and a VM may have relatives of them: SCSI, Apple's own chips (`AppleARMIODevice` and the like), CD and DVD, Wi-Fi.

Also left out are keys that the kernel doesn't read. It takes from an entry only what begins with `OS`, `IO`, `_`, `Apple` or `kOS`, and a few `CFBundle...` keys. The rest is
for programs, which read it from the driver's bundle: copyright, name of the compiler and the like, and the second list of excluded drivers. The Intel start has done the same by default since 24 December
([boot-decisions.md](../boot-decisions.md), entry 23), with the same code, `vmm/hv/src/lib/firmware/kctrim.c`.

## Risks

- A description left out by mistake shows as a device that isn't there, or as a start that waits. `DRIVER_LIST=apple` tells whether it's this.
- A program that asks the kernel for its catalogue of descriptions (`IOCatalogueGetData`) gets fewer. All drivers are still there.
