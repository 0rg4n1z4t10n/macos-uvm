A test app for Apple silicon Macs with macOS 15.4 or later. It isn't a release of uvm.

It starts macOS in a small virtual machine, times each stage up to the first command answered inside it, and can show apps from the
virtual machine in windows of the Mac: Terminal, Calculator, Disk Utility, recovery's Web Browser and Safari.

- **New since 0.0.9:** windows show their content. Until now every drawing command in the virtual machine failed, because the virtual graphics
  card offered more than Apple's framework grants this app. Test Drawing tries eight settings, one start each, and says for each whether
  red is red; each app starts after the same check. Web Browser and Safari should no longer wait for a key store that never answers. Calculator
  uses the libraries among Safari's files.  The start with all protection on should work: programs signed for pointer checks no longer stop at once.
- **Downloads:** nothing for the report and recovery's apps if the files of 0.0.7 or later are still there, else about 1.7 GB. Safari and Calculator download 2.5 GB more,
  once.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari or Calculator, which need 20 GB free while their disks are
  made. Remove Files deletes all of it.
- **Network:** the virtual machine goes online through this Mac's connection. The report opens captive.apple.com and www.apple.com, Safari
  www.apple.com.
- **Time:** Test Drawing takes about 5 minutes, Time Starts at most 12, after the download. An app ends when you quit it, or after 20 minutes.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
