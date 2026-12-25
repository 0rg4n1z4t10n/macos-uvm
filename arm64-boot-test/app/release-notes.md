A test app for Apple silicon Macs with macOS 15.4 or later. It isn't a release of uvm.

It starts macOS in a small virtual machine, times each stage up to the first command answered inside it, and can show apps from the
virtual machine in windows of the Mac: Terminal, Calculator, Disk Utility, recovery's Web Browser and Safari.

- **New since 0.0.8:** an app starts only once the virtual machine's window server takes connections, before it could be too early and quit at
  once; Calculator, copied from this Mac into the virtual machine; the report types a command into Terminal; the virtual machine powers off
  when macOS in it shuts down; the first command should answer up to 0.03 s sooner, which the report measures.
- **Downloads:** nothing for the report and recovery's apps if 0.0.7's or 0.0.8's files are still there, else about 1.7 GB. Safari downloads 2.5 GB more,
  once.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari, which needs 20 GB free while its disks are
  made. Remove Files deletes all of it.
- **Network:** the virtual machine goes online through this Mac's connection. The report opens captive.apple.com and www.apple.com, Safari
  www.apple.com.
- **Time:** the report takes at most 12 minutes after the download. An app ends when you quit it, or after 20 minutes.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
