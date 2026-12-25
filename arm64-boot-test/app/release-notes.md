A test app for Apple silicon Macs with macOS 15.4 or later. It isn't a release of uvm.

It starts macOS in a small virtual machine, times each stage up to the first command answered inside it, and can show apps from the
virtual machine in windows of the Mac: Terminal, Calculator, Disk Utility, recovery's Web Browser and Safari.

- **New since 0.0.13:** **Remote Session…** lets one SSH key into the test VM through a tunnel in your own Cloudflare account. Nothing of it runs or is downloaded before you
  press it. README.md says what it can reach.
- **New since 0.0.12:** the app's name in the Dock. An app stays in the Dock after its last window closes if it does so on any Mac; a click on its icon
  asks it for a window, Quit asks it to end, and a second Quit ends the virtual machine. 
  The report says where an app stands that doesn't react or crashes.
  "Terminal, graphics card in its own process" tries the card's newest mode against the see-through title bar.
- **Downloads:** nothing for the report and recovery's apps if the files of 0.0.7 or later are still there, else about 1.7 GB. Safari and Calculator download 2.5 GB more,
  once.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari or Calculator, which need 20 GB free while their disks are
  made. Remove Files deletes all of it.
- **Network:** the virtual machine goes online through this Mac's connection. The report opens captive.apple.com and www.apple.com, Safari
  www.apple.com.
- **Time:** Test Drawing takes about 2 minutes, Time Starts at most 12, after the download. An app ends when you quit it, or after 20 minutes.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
