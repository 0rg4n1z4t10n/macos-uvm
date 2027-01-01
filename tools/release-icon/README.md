# macOS's own icon for a VM's window

`release-icon.sh RECOVERY OUT.icns` takes it out of a recovery system that is on the Mac already, `BaseSystem.dmg` or a folder where that is mounted. Nothing of Apple's is in this repository: each user's Mac takes the icon from
what it downloaded itself.

## Where it is

One rule holds for every release from 10.7 to 27, Intel and Apple silicon alike. At the top of the recovery system's volume stands the installer that its first window starts, `Install ….app`, and in it:

| macOS | File in `Contents/Resources` | Biggest picture |
|---|---|---|
| 10.7 | `InstallAssistant.icns`, the installer's own icon, as there is no other | 1024 |
| 10.8 to 10.10 | `ProductPageIcon.icns` | 1024 |
| 10.11 to 27 | `ProductPageIcon.icns` | 256 |

`ProductPageIcon.icns` is the release's picture alone, which the installer's window shows. `InstallAssistant.icns` beside it is the picture with the installer's arrow. An icon in the Dock takes 256 points at most on a Retina display at
its usual sizes, so the small ones do.

The app's name changes with the release, and 10.13.5's recovery system for a new model says `High Sierra Beta`, so look for `Install *.app` at the top and not for a name. `System/Library/CoreServices/Install in Progress.app`
is something else.

Recovery is part of every way in which we get a macOS (the recovery service, whole updates, restore images, installers), so a full macOS has its icon from there too, and no second place is needed. When there is no such file, keep
the app's own icon.

## How it was looked at

The workflow "Where a release keeps its icon" opened the recovery systems on Linux and printed names, formats, sizes and the area that is drawn on, never a picture: 10.7.5, 10.8.5, 10.9.5, 10.10.5, 10.11.6, 10.12.6, 10.13.5,
10.13.6, 10.14.4, 10.14.6, 10.15.3, 10.15.7 and the first and last of 11 to 26 for Intel; 11.0.1, 12.0.1, 13.7.8, 14.8.10, 15.8.5, 26.7.5, 27.0 and 27.3.1 for Apple silicon.
