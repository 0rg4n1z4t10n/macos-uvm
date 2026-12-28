# App Store and iOS apps: what is there, what is missing, what to try first

As of 26 December 2026, from a session in the VM with all of the Mac's libraries (macOS 27.3.1). Nothing here signs in anywhere, touches a licence check or decrypts an app.

## What is there

The library cache of the cryptex, which the VM already has with the full start, holds more than recovery uses. All of these load in the VM:

| For | Loads | Doesn't load |
| --- | --- | --- |
| App Store | AppStoreDaemon, AppStoreKit, AppStoreComponents, JetEngine, JetUI, AppleMediaServices and its UI, StoreFoundation, StoreKit, CommerceKit, iTunesCloud | FairPlay, CoreFP, CoreADI |
| An account | AuthKit and its UI, AppleAccount, Accounts | |
| iOS apps | FrontBoard, FrontBoardServices, UIKitMacHelper, InstalledContentLibrary, MobileInstallation, RunningBoardServices | UIKit and UIKitCore in a program for macOS. In one marked for Catalyst they load |

The names in the last column are what we tried. A library may be there under another name.

Loading isn't running: most of these are the front of a program that has to be there too.

## What is missing

| Piece | Why | Where it is | Cost in the base layer |
| --- | --- | --- | --- |
| `UIKitSystem.app` and its launchd job | A program with UIKit runs up to its first scene and ends, since nobody offers `com.apple.frontboard.systemappservices` | The Mac's system volume | To be measured |
| UIKit's resources in `/System/iOSSupport` | Its code is in the cache, its pictures and strings aren't | The Mac's system volume | To be measured |
| A trust cache for the app's disk | The kernel's signature check refuses a program for iOS with an ad hoc signature | Ours to make, as for our other layers | A few hundred bytes |
| `App Store.app`, `appstoreagent`, `storeaccountd`, `akd` and their jobs | Not in recovery | The Mac's system volume | To be measured |
| FairPlay's service | Apps from the App Store are encrypted, and Apple's own service opens them for an account that owns them | The Mac's system volume | Left alone until somebody signs in |

## What the session with 0.0.26 showed

The Mac's own parts were on a disk of the VM: 7.4 GB, as copied whole. The Mac ran macOS 26.7.2, the VM 27.3.1.

- **The App Store** ends at its start: it asks `AppStoreKit` for a function that the library of 27.3.1 no longer has. A program of one macOS release and libraries of another don't go together,
  so its parts have to come from Apple's own full system of the VM's version. The copy from the Mac is gone from later builds.
- **`UIKitSystem`** runs as a job of launchd once its limit to a login session is taken out of the job.
- **Our own small UIKit program, marked for Catalyst, opens its window**, 1024 x 768 points, with its label drawn and a yellow button that works. So `UIKitSystem` and UIKit's
  resources are enough for that kind.
- **Marked for iOS**, the same program is refused by the kernel, unless whoever starts it says that it wants an iOS program (`posix_spawnattr_set_platform_np` with platform 2; LaunchServices does that
  for a normal start). With that it runs up to `libsystem_secinit`, which ends it: "Invalid iOS app: missing or invalid entitlements, need at least "application-identifier"". Our test
  app has one from 0.0.27 on.
- **An open-source app** hasn't been tried.

A sign-in is for the owner of the account to do, in the VM's own window. What it needs from us first: a network in the VM, `akd` and the keychain's services. A download also needs `appstoreagent`, and
an install `installd` with a container for the app.

An app from the Mac itself: the owner picks one app in the Mac's own open panel, and the VM gets a read-only disk image of that one alone, with its trust cache. An app from the App Store stays
encrypted on that disk, and this path doesn't change that.
