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

## The first hour with 0.0.25

The full start of the night session mounts one more disk with what the Mac's system has and recovery lacks. In this order, since each step needs the one before:

1. Is the disk there? If not, `/private/tmp/shown/host-error.txt` says why.
2. Sizes of the pieces in the table above, for the cost column.
3. A writable cover over `/System/Library` (`mount_tmpfs -o union`) with links to those pieces. Rehearsed: the cover works, `bindfs` doesn't exist.
4. The job of `UIKitSystem`, loaded with `launchctl bootstrap`. Rehearsed with `MenuBarAgent`: a job file in `/private/tmp` is enough, and it must exist before the program that needs it.
5. Our own small app for iOS, `/Volumes/layer-1/Hello.app`, whose hash is in the trust cache. Its log says how far it gets: started, UIKit loaded, first scene.
6. An open-source app for iOS, unencrypted, from its maker. The VM has no network, so it comes in over the session. It needs a trust cache of its own, so it can run only after a restart with it.
7. `App Store.app` without an account: does a window open, and which services does it ask for in vain? Without a network it can only show its frame and an error. That's enough to find the list.

A sign-in is for the owner of the account to do, in the VM's own window. What it needs from us first: a network in the VM, `akd` and the keychain's services. A download also needs `appstoreagent`, and
an install `installd` with a container for the app.

An app from the Mac itself: the owner picks one app in the Mac's own open panel, and the VM gets a read-only disk image of that one alone, with its trust cache. An app from the App Store stays
encrypted on that disk, and this path doesn't change that.
