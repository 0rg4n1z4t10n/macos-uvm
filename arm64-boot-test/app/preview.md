# uvm Preview, for Apple silicon

Starts macOS in small virtual machines on Hypervisor.framework and shows their apps in windows of your Mac: the Recovery of 11.0.1 to 27.3.1, one app at a time, and for some versions all of macOS. It's a preview of what
`uvm` will do on Apple silicon Macs, as an app of its own: it doesn't use uvm's images, and uvm doesn't need it. Needs macOS 15.4 or later.

On an M5 Max a command inside a Recovery answers about 0.1 to 0.2 s after the start. Terminal shows its window about a second after the click, from the second start on.

## Install

Drag the app to Applications. It's signed ad hoc and not notarized, so macOS blocks its first start. Either allow it under System Settings, Privacy & Security, Open Anyway, or run
`xattr -cr "/Applications/uvm Preview.app"`, or sign it with your own certificate:

```sh
bash "/Volumes/uvm Preview VERSION/sign.sh" "Developer ID Application: …"
```

## Use

- **Pick a version** at the left, Recovery or Full, then an app or the desktop, and press **Start**. Before anything is downloaded, a question names the size. Several can run at once.
- **Full** was made and started so far in 12.6.1, 13.0, 13.6, 14.0, 14.6.1, 15.0, 15.6.1, 26.0 and 26.4 to 26.6.2, and 27.3.1 from a disk made during development. Its user is `tester`, with the password `uvm-tester`. For 27.3.1 an app can also start alone, much sooner, with "Fast, on Recovery's start".
- **macOS 11 draws on the graphics card.** 11.0.1 to 11.3.1 take macOS 11.4's graphics drivers for that, so they aren't that macOS alone. The tick "On the graphics card" turns it off.
- **Automatic Tests…** starts the versions you pick by itself, opens their apps and says which draw and end. **Save Results…** gives one file to pass on.
- **macOS 10.7 to 10.15**, for Intel Macs, runs in these tests only. It needs the file `smc-keys` in the app's folder, with two values that an Intel Mac gives its macOS. The app neither brings nor makes it, and without it these
  versions are greyed out.
- **Test Drawing** checks the pictures that the VM draws, and **Time Starts** measures many starts. Both print a report that you can copy.
- **Stop** ends a VM. **Delete** takes one version's files away, **Remove Files** everything that the app keeps.

## What it does on the Mac

- **Downloads:** 1.7 GB from Apple's server for the first start, and the recovery system's key. Another version's Recovery takes 0.5 to 1.7 GB, a full macOS up to 17 GB, Safari and Calculator of 27.3.1 2.5 GB more. Nothing before you press a button.
- **Disk:** about 5.5 GB in `~/Library/Caches/macos-uvm-boot-test`, 4 to 6 GB for each further Recovery, 14 to 20 GB for a full macOS, which needs about 26 GB while it's made. 16 GB of the disk stay free, 35 GB during the automatic tests.
- **Memory:** up to 8 GB for each VM.
- **Permissions:** none, no administrator password, and no change to the Mac's settings.
- **Network:** the VM reaches the internet through a small router inside the app, but neither this Mac nor its local network. For a full macOS 13 or later Apple's signing service is asked once, with a made-up number and nothing of your Mac. Nothing else is sent.
- **Files:** the VM sees none of this Mac's but a copy of its Calculator. What it writes in a Recovery is gone when it ends.
- **Clipboard:** text that you copy goes into the VM only when you paste there, and what you copy there comes to the Mac. **Share Clipboard** in the VM menu switches that off.
- **Protection:** some of macOS's own checks are off inside the VM, for speed. None of the Mac's are. The list, with how to have each one back, is in
  [docs/apple-silicon/decisions.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/master/docs/apple-silicon/decisions.md).

## Known faults

- The full 27.0 to 27.3.1 couldn't be made in the newest test run, so expect that to fail. The cause isn't known yet. The fast start needs the full 27.3.1. The Recoveries are not affected.
- Messages and Wireless Diagnostics of 27.3.1 show nothing. Now and then the Apple logo of the full 27.3.1 stays for up to 22 s.
- The whole Recovery stops at its page "Activate Mac". Its apps open one by one.
- No sound, no Apple account, no apps from the App Store and no iOS apps in the VM.
- The rest: [docs/apple-silicon/broken.md](https://github.com/0rg4n1z4t10n/macos-uvm/blob/master/docs/apple-silicon/broken.md).
<!-- temporary: builds the Preview app in CI -->

