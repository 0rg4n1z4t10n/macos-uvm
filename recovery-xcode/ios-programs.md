# What iOS's programs want from the system: notes for other work

For whoever runs iOS programs in a VM, on Apple silicon as well. Everything here was seen with the iOS 18.5 Simulator in Recovery on Intel, 23 to 26 December;
what it means for iOS apps that run directly on an Apple silicon Mac is inferred and marked so.

**The Simulator brings its own iOS.** Its programs talk to iOS's own `launchd_sim`, `backboardd`, `SpringBoard`, `runningboardd`, `lsd` and 355 more, all from the runtime.
From the VM's macOS they use little. An iOS app on an Apple silicon Mac has none of these: there macOS's own `UIKitSystem`, `runningboardd`, `lsd` and window server do that work *(inferred)*.

What cost us time, and probably returns:

1. **Not as root.** Several of iOS's settings are asked for "as mobile", which means the normal user. As root a service ended up asking itself. Make a user (`vmm/recovery/services/accounts/uvm-adduser`),
   and start programs in that user's launchd domain (`guest/user.sh`: `launchctl asuser`, then change the user; `su` refuses without `pam`).
2. **Never without the services that others wait for.** Most missing services only give an error. Some clients ask again without end: device management `dmd`, map data `geod`, navigation `navd` (270 calls a second,
   68,000 log lines in 40 s). Others wait without a limit: `nanoregistryd`. The system log says `failed lookup` for the first kind; the second shows only in where a program's threads stand (`guest/stacks.sh`).
3. **Files that Recovery lacks and nobody names in an error:**
   - `OpenCL.framework`: without it everything stays white.
   - `AudioDSP.component`, `AudioCodecs.component`: without them `coreaudiod` aborts and is started again for ever; iOS then waited 750 s in a start.
   - `RawCamera.bundle`, `CoreMaterial`, `SystemAppearance.bundle`: read by whatever draws.
   - The whole list is `added.txt`, 91 paths.
4. **`xpcroleaccountd` wants `/private/var/db/com.apple.xpc.roleaccountd.staging` with mode 700,** or services that run under a role account never start, with no message at the caller.
5. **`ReportCrash` can hang on one crashed program and use a processor for ten minutes.** Leave it out.
6. **Apps are known by their full path.** iOS's `lsd` registers every app again, one by one, when the system is mounted somewhere else than last time: two minutes and more, and the widgets are drawn anew.
7. **No graphics card is needed** for UIKit and SwiftUI: they draw in software, home screen, text and taps included. Metal hasn't been tried.
8. **Accessibility must answer** before XCTest does anything on the screen. That is the last thing to work, and it needs the user of point 1 and a phone that has calmed down.

Of macOS's own services these ran for the Simulator: `services-used.md`. `lsd`, `runningboardd`, `containermanagerd`, `iconservicesagent`, `cvmsServ`, `launchservicesd`, `tccd`, `trustd` and
`cfprefsd` were among them, so an iOS app on macOS will want them too *(inferred)*. On Apple silicon the sandbox's `containermanagerd` waits for the key store (`docs/journey/notes/apple-silicon-07-key-store.md`),
which our Intel VM doesn't have, so that part is new there.

**Another way to run iOS apps on Apple silicon:** the Simulator itself, as here. Its programs are the Mac's own processor's, no App Store encryption is involved, and it needs neither a window nor a login. It runs only apps
built for the Simulator, not those from the App Store.
