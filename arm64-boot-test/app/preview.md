# uvm Preview, for Apple silicon

Starts macOS in a small virtual machine on Hypervisor.framework and shows its apps in windows of your Mac: Terminal, Calculator, Disk Utility, Startup Disk, RepairAssistant,
recovery's Web Browser, or Safari. It's a preview of what `uvm` will do on Apple silicon Macs, as an app of its own: it doesn't use uvm's images, and uvm doesn't need it.
Needs macOS 15.4 or later.

The VM's system is Apple's own recovery system of macOS 27.3.1 with a first process of ours, and it starts about 40 of its 240 background services. A command inside it answers about
0.2 s after the start on an M5 Max. An app's window takes a few seconds.

## Install

Drag the app to Applications. It's signed ad hoc and not notarized, so macOS blocks its first start. Either allow it under System Settings, Privacy & Security, Open Anyway, or run
`xattr -cr "/Applications/uvm Preview.app"`, or sign it with your own certificate:

```sh
bash "/Volumes/uvm Preview VERSION/sign.sh" "Developer ID Application: …"
```

## Use

- **Open in the VM** opens one app. Its menus are in the Mac's menu bar while it's in front, and its Dock icon lists its windows. The item in the menu bar switches between the app's windows and the
  VM's whole screen.
- **Test Drawing** checks the pictures that the VM draws, and **Time Starts** measures many starts. Both print a report that you can copy.
- **Stop** ends the VM. It also ends when you quit the app inside, or after 20 minutes.
- **Remove Files** deletes everything that it keeps on the Mac.

## What it does on the Mac

- **Downloads:** 1.7 GB from Apple's server, once, read out of Apple's restore image for macOS 27.3.1, and the recovery system's key. Safari and Calculator take 2.5 GB more. Nothing before you press a button.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, and 7.9 GB more with Safari or Calculator, which need 20 GB free while their disks are made.
- **Permissions:** none, no administrator password, and no change to the Mac's settings.
- **Network:** the VM reaches the internet through a small router inside the app, but neither this Mac nor its local network. Nothing is uploaded.
- **Files:** the VM sees none of this Mac's but a copy of its Calculator. What it writes is gone when it ends.
- **Clipboard** (new, hardly tested): text that you copy goes into the VM only when you paste there, and what you copy there comes to the Mac. **Share Clipboard** in the VM menu switches that off.
- **Protection:** some of macOS's own checks are off inside the VM, for speed. None of the Mac's are. The list, with how to have each one back, is in
  [docs/apple-silicon/decisions.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/master/docs/apple-silicon/decisions.md).

## Known faults

- In full screen, a new tab or a change of tabs leaves it, Return to Default Size stretches the picture, and other windows can show the full screen's picture.
- Cmd+` and a window picked in Mission Control don't bring that window to the front in the VM.
- In the VM's whole screen its menu bar shows but doesn't open.
- The Mac's Dock has one icon for the VM and not one for each app in it.
- Its Dock icon is a drawn blank one in the whole screen.
- Arrow keys have stopped working in Terminal once, for a while.
- No sound, no apps from the App Store, no iOS apps and no Intel programs in the VM yet.
