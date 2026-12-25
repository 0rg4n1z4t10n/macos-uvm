A test app for Apple silicon Macs with macOS 15.4 or later. It isn't a release of uvm.

It starts macOS in a small virtual machine, times each stage up to the first command answered inside it, and can show apps from the
virtual machine in windows of the Mac: Terminal, Calculator, Disk Utility, recovery's Web Browser and Safari.

- **New since 0.0.10:** the graphics card runs in the mode that didn't crash, and its pictures are fetched 60 times a second, not only when Apple's
  framework tells of one. Test Drawing compares five ways to do that and says where the window server waits, then asks the key store in four short
  starts why apps with a sandbox (Web Browser, Calculator, Safari) hang. Apps open without waiting for a drawing check. All of it is unproven on a real Mac.
- **Downloads:** nothing for the report and recovery's apps if the files of 0.0.7 or later are still there, else about 1.7 GB. Safari and Calculator download 2.5 GB more,
  once.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari or Calculator, which need 20 GB free while their disks are
  made. Remove Files deletes all of it.
- **Network:** the virtual machine goes online through this Mac's connection. The report opens captive.apple.com and www.apple.com, Safari
  www.apple.com.
- **Time:** Test Drawing takes about 4 minutes, Time Starts at most 12, after the download. An app ends when you quit it, or after 20 minutes.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
