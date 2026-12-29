# The apps that macOS brings: does each one work?

Pedro, 28 December 2026: "We should test each and every application that comes pre-bundled in Recovery and Full and make sure all of them run in both Recovery and Full environments as expected." And: "Move fast and break things, but then make sure to fix everything before comiting to master."
So tests go on beside the other work, and **this table is the gate for a merge to master**. Nothing counts as passed that wasn't checked.

State: no app has been tested with this yet. The lists below are read from Apple's own images; the programs are built on Linux and wait for their first run.

## What there is

From Apple's restore images and whole updates, by names only ([bundled.json](bundled.json), made by `compat/arm64/catalogue.py` and `compat/apps/merge.py`):

| macOS | Apps with a window of their own | Agents, background | Apps in its recovery | Lack at most two libraries in recovery | Main job needs something a test VM lacks |
|---|---|---|---|---|---|
| 27.3.1 | 98 | 106 | 19 | open | 24 |
| 26.6.2 | 93 | 99 | 18 | 42 | 25 |
| 15.6.1 | 87 | 95 | 16 | 40 | 22 |
| 14.6.1 | 81 | 95 | 16 | 39 | 20 |
| 13.6 | 76 | 90 | 16 | 35 | 19 |
| 12.6.1 | 73 | 88 | 17 | 38 | 17 |
| 11.7.11 | 72 | 80 | not read | open | 16 |

- **27.3.1:** its recovery opens with the key that Apple's server gives to whoever asks. The full system's list comes from the running system (`uvm-apps list`), so what each app lacks in recovery isn't counted yet.
- **Safari** from 13 on is in a part of its own and is missing from the lists above, though not from the test.
- **11.7.11's recovery** couldn't be read: its update holds no plain recovery disk.
- **Agents and background programs** have no window that a person opens. They are listed, and tested only through the apps that use them.
- **"Lacks at most two libraries"** counts what a program names directly. What those libraries need in turn comes on top, and so do services.

## First results: full 27.3.1 (29 December 2026)

One run on an M5 Max of every program that comes with it, 204 in all: 98 apps and 106 agents and helpers. The test opens each, looks whether it draws and answers, opens a menu and quits it. **No program crashed
while it was tested.** A second pass then gives an app its own job. "Works" means that this job was done; an app that only opened is never called working.

| State of the 98 apps | | |
|---|---|---|
| works | 44 | Activity Monitor, AddPrinter, Archive Utility, Audio MIDI Setup, Automator, Books, Calculator, Calendar, Certificate Assistant, Chess, Clock, ColorSync Utility, Console, Contacts, Digital Color Meter, Directory Utility, Disk Utility, Finder, Folder Actions Setup, Font Book, Freeform, Grapher, Installer, Journal, Keychain Access, Music, Notes, Photos, Podcasts, Preview, Print Center, QuickTime Player, Safari, Safari, Script Editor, Shortcuts, Stickies, System Settings, Terminal, TextEdit, Ticket Viewer, Tips, VoiceOver Utility, WidgetKit Simulator |
| opens | 13 | Accessibility Reader, App Store, Dictionary, Language Chooser, Maps, News, Reminders, Screen Time, SettingsPlaceholder, ShortcutsActions, Stocks, SystemIntents, Weather |
| opens, rest not testable | 27 | AirPort Utility, Apple Diagnostics, Batteries, Bluetooth File Exchange, Desk View, Enhanced Logging, Expansion Slot Utility, FaceTime, FamilyExtensionHost, Feedback Assistant, FindMy, Games, Home, Image Capture, Image Playground, iPhone Mirroring, Magnifier, Mail, Medical Imaging Calibrator, Paired Devices, Passwords, Phone, Photo Booth, Pro Display Calibrator, Screen Sharing, TV, VoiceMemos |
| fails: no window | 5 | AVB Configuration, BluetoothSetupAssistant, Messages, PeopleMessageService, PIPAgent |
| fails: draws nothing | 1 | DVD Player |
| fails: ended by itself | 2 | UserNotificationCenter, Wireless Diagnostics |
| fails: hangs | 2 | AuthorizationPromptService, rcd |
| not tested | 4 | Erase Assistant, Migration Assistant, Rosetta 2 Updater, Setup Assistant |

- **Time:** half of the 82 apps that drew a window had it drawn within 477 ms of being opened, all within 3.9 s.
- **An open question isn't a fault:** a welcome, a sign-in or an alert keeps an app from quitting. Such apps count as opened. Seven were looked at by hand (picture and words); `seen` in `bundled.json` says what was there.
- **No window can be right:** Preview and QuickTime Player show none without a document, and did their job when they were given one. The others under "no window" are still to be looked at one by one.
- **Jobs to be repeated:** the one of Reminders (our list has a wrong step), and six that need a network, which the test VM had none of: App Store, Dictionary, Maps, News, Stocks and Weather. They stand under "opens" until then.
- **Agents and helpers:** 83 of the 106 showed no window or ended by themselves, as most are made for; that isn't counted as a success. 17 stood out: they hang, don't start, don't quit, draw nothing or have no menu.
- Three helpers of macOS crash in the VM whatever app is open (`docs/apple-silicon/broken.md`); they count against no app.

## bundled.json

One entry per app and version, newest macOS first. Other programs read it, so these fields stay as they are:

| Field | What it holds |
|---|---|
| `name`, `path`, `id`, `version`, `build` | From the app itself |
| `kind` | `app`, `agent` or `background` |
| `macos`, `system` | The version; `full`, `recovery` or `both` |
| `state` | `{"full": ..., "recovery": ..., "recovery start": ...}`, the last for the full system on recovery's start and only where it was tried: `works`, `opens` (its job unchecked), `opens, rest not testable`, `fails: ` and how, `helper: ` and what it did (agents without a window), `helper: ` and what it did (agents without a window), `helper: ` and what it did (agents without a window), `helper: ` and what it did (agents without a window), `not tested`, `not there` |
| `recovery lacks`, `services recovery lacks`, `test VM lacks`, `may use` | Only where there's something to say |

An app of the full system that recovery hasn't is `not there` in recovery; `recovery start` says how it does with the full system's disk (the second half, below).

## The test, the same for each app and version

`uvm-apps` ([bundled.m](../../arm64-boot-test/guest/bundled.m)) runs inside the VM, in the session of its user. It reads windows by the names that apps give to screen readers, and pictures only to count colors. It changes nothing in an app.

| Pass | What it does | What it notes |
|---|---|---|
| **1. `test`** | Opens the app, waits for a window, looks at its picture, asks whether it answers, opens one menu, asks it to quit | Times to process, window and first real picture; crash reports; windows of other programs, such as questions for a permission; whether it quits within 6 s |
| **2. `do`** | One small real job per app, with clicks and keys as from a person ([bundled.txt](../../arm64-boot-test/guest/bundled.txt)) | Whether the result is there: 42 in Calculator, a typed line in TextEdit's saved file, a sum made by a page in Safari |

- **Verdicts of pass 1:** runs, crashes, hangs, doesn't start, ended by itself, no window, draws nothing, doesn't quit, no menu, left out.
- **Verdicts of pass 2:** does its job, doesn't do its job (with the step that failed), not checked, not testable (with the reason).
- **"Runs" isn't "works".** An app has passed only with both.
- **Weak checks** are marked in bundled.txt: they only see that the first view has its contents. They count as "opens with contents", not as a pass of the job.
- **Left out at first:** apps that can end the session, such as Migration Assistant. They come last, one by one.
- **Each app once with the fast start and once with the unchanged one.** An app that fails only with the fast start shows which of our cuts was too much.
- **Pictures** stay on the Mac, one per app and pass. A verdict that isn't "runs" is looked at before it's called a fault.

A run goes on where it stopped. It takes 5 to 25 s per app, about 20 minutes for a whole system, by the time limits in the program.

## What a test VM can't give

| Missing | Apps whose main job needs it |
|---|---|
| Apple Account (none of Pedro's is used) | App Store's downloads, FaceTime, Find My, Messages, Home, Phone |
| Camera, microphone | Photo Booth, FaceTime, Desk View, Voice Memos |
| An iPhone nearby | iPhone Mirroring, Phone, Desk View |
| Bluetooth, Wi-Fi card, DVD drive | Bluetooth File Exchange, Wireless Diagnostics, AirPort Utility, DVD Player |
| An Intel Mac | Boot Camp Assistant, Expansion Slot Utility |
| Apple's own displays | Pro Display Calibrator, Medical Imaging Calibrator |

For these, pass 1 still counts. Their state is "opens, rest not testable", which **never counts as passed**.

## The second half: the full system's apps in recovery

**What had to be added is the same for every app: the full system's own disk, read-only, of the same release.** Recovery's kernel and our first process start, and the full system's disk then takes the place of `/`. No app is copied or changed. Lists of files per app and folders laid over recovery's were tried first and given up: too large, and paths that apps and Apple's sandbox rules don't expect. How it's done and why each step is there: `arm64-boot-test/full/in-recovery/README.md` on the Apple silicon branch; it's a lab way so far.

So this is recovery's quick start with the full system's files, without a login. Recovery's own small library cache isn't enough for most of these apps.

27.3.1 on an M5 Max, 29 December 2026, 78 of the full system's programs tried:

| State | | |
|---|---|---|
| works | 36 | their own job is done, the same list of jobs as in the full system |
| opens | 6 | App Store, Dictionary, Maps, News, Stocks, Weather: the VM had no network |
| opens, rest not testable | 23 | |
| fails: hangs | 5 | Chess, FaceTime, Journal, Music, Phone |
| fails: doesn't do its job | 5 | Clock, Keychain Access, Podcasts, Safari, Script Editor |
| fails: ended by itself, no window | 2 | System Settings; Messages |
| not tested | 1 | Migration Assistant |

- **What works in the full system and not here:** Chess, Clock, Journal, Keychain Access, Music, Podcasts, Safari, Script Editor, System Settings. Several lack what only a login gives: Clock its first cities, Keychain Access the login keychain, Chess a service that waits for the first unlock.
- **Podcasts** may be the test's fault: the picture shows the "Home" that the test didn't find.
- **Menus:** 35 apps drew and answered, but the test couldn't open a menu. That's the start's fault, not one app's, and isn't explained. They count as opened here, and only a done job counts as "works".
- **Not tried yet:** 20 apps of the 98, all in CoreServices, and every agent but one.

## Sources

Apple's images only. Nothing was copied from other projects.
