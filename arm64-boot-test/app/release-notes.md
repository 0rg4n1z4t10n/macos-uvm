A test app for Apple silicon Macs with macOS 15.4 or later. It isn't a release of uvm.

It starts macOS in a small virtual machine, times each stage up to the first command answered inside it, and can show apps from the
virtual machine in windows of the Mac: Terminal, Calculator, Disk Utility, recovery's Web Browser and Safari.

- **New since 0.0.11:** one pointer, which is where the VM thinks it is; the app's icon and name in the Dock; no black flash when a window closes, and
  no icon left in the Dock after the last one. Terminal can also open in a dark look with solid backgrounds, to find out why its title bar is see-through.
  A third way starts the VM's window server 5 seconds later, when the graphics card is surely ready.
  The report says where the VM's window server is 10 and 35 seconds after its start, because it draws nothing in the first 30. All of it is unproven on
  a real Mac.
- **Downloads:** nothing for the report and recovery's apps if the files of 0.0.7 or later are still there, else about 1.7 GB. Safari and Calculator download 2.5 GB more,
  once.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari or Calculator, which need 20 GB free while their disks are
  made. Remove Files deletes all of it.
- **Network:** the virtual machine goes online through this Mac's connection. The report opens captive.apple.com and www.apple.com, Safari
  www.apple.com.
- **Time:** Test Drawing takes about 2 minutes, Time Starts at most 12, after the download. An app ends when you quit it, or after 20 minutes.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
