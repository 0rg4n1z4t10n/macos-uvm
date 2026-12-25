A test app for Apple silicon Macs with macOS 15.4 or later. It isn't a release of uvm.

It starts macOS in a small virtual machine, times each stage up to the first command answered inside it, and can show recovery's own Web Browser,
on Safari's engine, from the virtual machine in a window of the Mac.

- **New since 0.0.6:** the real base (Apple's recovery system) on a disk or in memory, network, layers, the command that uvm will call, and
  a browser in a window.
- **Downloads:** about 1.7 GB from Apple's servers in all, only after you press a button. Parts that 0.0.6 left behind (about 335 MB) are used
  again.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`. Remove Files deletes it.
- **Network:** the virtual machine goes online through this Mac's connection. The report opens captive.apple.com and www.apple.com.
- **Time:** the report takes at most 12 minutes after the download.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
