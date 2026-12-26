A test app for Apple silicon Macs with macOS 15.4 or later. It isn't a release of uvm.

It starts macOS in a small virtual machine, times each stage up to the first command answered inside it, and can show apps from the
virtual machine in windows of the Mac: Terminal, Calculator, Disk Utility, recovery's Web Browser and Safari.

- **New since 0.0.25:** a session for the night also copies Rosetta from this Mac, if it's installed: Apple's own files of it, the library cache for Intel programs and the Intel part of a few of
  macOS's own tools, up to a few GB in the same folder, if 15 GB are free. The virtual machine gets them read-only.
- **New since 0.0.24:** the whole screen has the virtual machine's own menu bar, with the Apple menu and the menus of the app in front. The Mac's menu bar then has only "VM" and "Window".
- **New since 0.0.23:** Safari shows pages. Menus, popovers and dialogs have their own shape, a menu closes when another app or Space comes to the front, and dialogs no longer lie over other apps.
  Copy and paste between the Mac and the virtual machine: the Mac's clipboard is read only when something is pasted in one of the virtual machine's windows, never what a password manager marks
  as secret, never in a remote session, and "Share Clipboard" in the VM menu switches it off. The green button gives a window a full screen. App windows go up to the Mac's menu bar. The whole
  screen has the VM's own name, Dock menu and macOS's blank icon, and no empty strip. Calculator's symbols come from this Mac. A session for the
  night also copies what this Mac's own system has and recovery lacks, such as the parts for iOS apps and the App Store, up to about 8 GB in the same folder, if 25 GB are free.
- **New since 0.0.22:** an item in the Mac's menu bar switches between the app windows and the whole screen, in place of the shortcut, and the whole screen has a Dock icon of its own. Calculator
  and Safari open. A session for the night puts this Mac's folders of the frameworks that recovery lacks on one more disk, up to a few GB in the same folder.
- **New since 0.0.21:** a remote session for the night, with a button of its own. It ends after twelve hours or with Stop, starts the VM again when it ends by itself, and keeps the Mac awake while it
  has power. From inside, pictures of the VM's own windows can be asked for, which the app draws itself.
- **New since 0.0.20:** Calculator and Safari get past the crash at their start. The virtual machine no longer draws a pointer of its own, and the Mac's takes the shape that the app wants. A
  new window stays in the Mac's own color, with a spinner if it takes long, until the app has really drawn. A swipe with two fingers goes to the page before. The whole screen of the virtual
  machine in one window or in full screen, in place of the app windows, and back while everything runs: Show Whole Screen in the VM menu and in the menu of the Dock icon.
  The screen takes the size of that window.
- **New since 0.0.19:** only the Mac's pointer shows, with the shape that the app wants. Web Browser
  should keep its address bar over white pages and open new tabs. Calculator should have its letters, and Safari its window. The app's icon stays in the Dock.
- **New since 0.0.17:** Calculator's window comes up. Its letters may show as question marks, because it needs other libraries than the rest. Web Browser is online. A question of an app, such as "Are you sure you want to
  exit", stays in the window it belongs to. An app's own entries in the menu of its Dock icon, such as Terminal's New Window with Profile. The yellow button sends a window into the Mac's Dock, and a click there
  brings it back. The virtual machine reaches the internet, but no longer this Mac or its network. Startup Disk has its icon.
- **New since 0.0.16:** RepairAssistant no longer hangs. A window comes up with its first picture, not black. Disk Utility shows the system's disk as mounted.
- **New since 0.0.15:** the app's own menus in the Mac's menu bar, its windows in the menu of its Dock icon, and windows that overlap each keep their own picture. Startup Disk and
  RepairAssistant can be opened too.
- **New since 0.0.14:** the first picture comes as soon as an app draws, not 30 s after the start. Disk Utility lists the virtual machine's disks. A click on the Dock icon and
  Quit reach the app the way macOS sends them.
- **Downloads:** nothing for the report and recovery's apps if the files of 0.0.7 or later are still there, else about 1.7 GB. Safari and Calculator download 2.5 GB more,
  once.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari or Calculator, which need 20 GB free while their disks are
  made. Remove Files deletes all of it.
- **Network:** the virtual machine goes online through this Mac's connection, but can't reach this Mac or other devices in its network. The report opens captive.apple.com and www.apple.com, Safari
  www.apple.com.
- **Time:** Test Drawing takes about 2 minutes, Time Starts at most 12, after the download. An app ends when you quit it, or after 20 minutes.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
