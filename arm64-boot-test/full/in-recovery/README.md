# The full system on Recovery's start

Recovery's kernel, our process 1 and the few jobs of Recovery that we keep, but the full system's volume as `/`. No login, no copy of an app. Tried with 27.3.1 only. A lab way so far: nothing in the app uses it.

1. The full system's disk is plugged in beside the base disk (`UVM_LAB_DISKS=DISK:ro`), its lists of trusted programs are named (`UVM_TRUST`), and the base disk takes writes that are thrown away (`WRITES`).
2. On the base disk lie `/usr/local/uvm/uvm-bind` (`guest/bind.c`) and, in `/usr/local/uvm/system`, `mount.sh`, `folders.sh`, `services-off.txt` (named `off.txt` in the lab), `launchd.plist` and the folder `LaunchDaemons`, both made once by `jobs.js`.
3. `BOOT_ARGS="serial=0 uvm.system=1 launchd_unsecure_cache=1"` turns it on. Process 1 runs `mount.sh`, calls `pivot_root`, runs `folders.sh`, tells the kernel to take the new root's shared libraries, and becomes the full system's own `launchd`.
4. `UVM_NOT_RECOVERY=1`: apps made with SwiftUI look for symbols by another name in Recovery and end.

| Change | Why |
|---|---|
| `pivot_root` | links over Recovery's folders give other paths, and Apple's loader, sandbox rules and XPC all go by paths. Apple's first process does the same. The kernel allows it to process 1 with an entitlement, to a sealed volume |
| the word `0xfffffe000a5cc9b8:14000003` (26C91) | lets programs other than process 1 ask for the new root's shared libraries. Left from trying by hand, to be tried without |
| memory disks over `/private`, `/Library`, `/Users`, `/Applications`, `/usr/local`, `/opt` | the VM's writes. The data volume is mounted read-only first: its folders and the system's are one place to the kernel, so the memory disks have to lie on them |
| `/usr`, `/sbin` and `/System/Library` a second time, with the kernel's own `nullfs` | what lies under a memory disk stays within reach, so a folder can be replaced by links and a few files of ours |
| `mount -P`, `fsck`, `tzinit`, `applekeystored`, `init_data_protection`, `BootCacheControl`, `cc_fips_test`, `aidearlyboot` do nothing | steps before launchd's services. The first is for volumes that aren't there. `fsck`, `tzinit` and `applekeystored` end with an error here, and then launchd stops the VM. The rest is left out in Recovery too |
| about 700 jobs, without what starts them unasked | apps find their helpers, and none runs before it's asked for. A file for each has to be there: launchd goes by the folder and takes only the contents from its list |
| `services-off.txt` | the 69 services that one app out of the full system does without, and what's for the login window or shows windows of its own. With a second `MenuBarAgent` beside ours no menu opens. With Notification Center 40 widgets start |
