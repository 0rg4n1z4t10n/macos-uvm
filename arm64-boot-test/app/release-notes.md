A test app for Apple silicon Macs with macOS 15.4 or later. It isn't a release of uvm.

It starts macOS in a small virtual machine, times each stage up to the first command answered inside it, and can show apps from the
virtual machine in windows of the Mac: Terminal, Disk Utility, recovery's Web Browser and Safari.

- **New since 0.0.7:** Terminal, Disk Utility and Safari besides Web Browser, Safari from the full system's parts on disks of its own; windows keep the same place on both screens; if no
  window opens within 60 seconds, the test says so, adds what the virtual machine was doing to the report, and ends by itself, and Stop
  does the same; the start with all protection on is repaired.
- **Downloads:** nothing for the report and recovery's apps if 0.0.7's files are still there, else about 1.7 GB. Safari downloads 2.5 GB more,
  once.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari, which needs 20 GB free while its disks are
  made. Remove Files deletes all of it.
- **Network:** the virtual machine goes online through this Mac's connection. The report opens captive.apple.com and www.apple.com, Safari
  www.apple.com.
- **Time:** the report takes at most 12 minutes after the download. An app ends when you quit it, or after 20 minutes.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
