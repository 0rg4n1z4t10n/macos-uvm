# What a start leaves for the next one

The first start of an app in the VM leaves two files on the Mac, and the Mac's own Metal leaves a third. With `UVM_KEEP_SETTINGS=1` Terminal leaves two more, its settings, after its first and its second start. All later VMs use them. On the owner's M5 Max they bring Terminal's first picture from 4.2 s to 2.25 s
after the click ([measured.md](measured.md)). Boot test 0.0.33 keeps macOS's list of installed apps too, another 0.11 s.

| In `kept/` | What it is | Made by | Used |
|---|---|---|---|
| `this-mac/` | Graphics programs that the Mac's graphics card can run, compiled from what the guest sends | Metal on the Mac, at any time (`MTLSetShaderCachePath`) | By Metal, in the process that runs the VM |
| `graphics-APP-HASH` | Metal's own files (`com.apple.metal`) and macOS's list of installed apps (`com.apple.LaunchServices.dv`, both of its files) from the guest's cache folders, as a tar file, 5.4 MB | The guest, 4 s after the first picture | Unpacked in the guest right after our agent's first answer, before the window server starts |
| `ahead-APP-HASH` | Which parts of macOS's own files were in the guest's memory at the first picture: paths, offsets and lengths, 230 KB | `uvm-ahead list` | `uvm-ahead read` reads them with three threads, beside launchd: about 400 MB in 0.14 s |
| `settings-1-terminal-HASH`, `settings-2-terminal-HASH` | Terminal's own settings (`com.apple.Terminal`), 37 KB each | Terminal in the guest, read out 4 s after the first picture of its first and of its second start | Put into the guest's settings folder before Terminal opens. The second takes the place of the first |

## Why

- **The same graphics programs were compiled twice at every start.** The guest's `/private/var` is empty each time, so its window server, its icon service and the app each start Apple's compiler. Then the Mac
  compiles what comes out for the real card. The guest's window server waits for that (`kern_SwapWait`), 0.35 s once before its first picture and once more for the first window, and every program that asks it something waits too.
- **The first look at each page waits for the disk,** about 5000 times in a start of Terminal. Meanwhile launchd runs small programs one after the other, and three of four processors have nothing to do.
- **An app's first start does more than all later ones.** Terminal imports its profiles and builds its Settings window unseen, 0.4 s, at its first and second start only. Each VM's start is the first ([decisions.md](decisions.md), 0.0.37). Keeping the
  settings is for one app by name, so it's off since 0.0.39.

## What it isn't

- **No state of a VM.** Nothing of what ran in it is in these files, only programs compiled from Apple's own code, and a list of places in Apple's files. The settings are the
  exception: they are what Terminal itself writes when nobody has changed anything yet. What you change in the first 4 s of one of those two starts would be in them, later changes never are.
- **No VM can change a kept file.** The guest gets a copy. The files are made once, by the first start of that app, and stay until something they depend on changes.
- **`this-mac` is the exception:** Metal adds to it whenever a guest draws in a new way. Its entries are found by a checksum of what was compiled, and only Metal on the Mac writes them.
- **One thing to know for runners:** the first start's files go to later VMs. For VMs that must not trust each other the first start has to be a clean one, such as at the end of building an image. The boot test takes the
  first start of each app that you open.

## When they're made anew

The names hold a checksum of the Mac's macOS build, the recipe of the VM's system disk and, for `graphics`, of the card's settings. A new version of any of them leads to new files. Old ones stay until Remove Files.

## Off

`UVM_KEEP=0` makes and uses none of them, and `UVM_VMM_SECURE=1` includes that. An app's settings are only kept with `UVM_KEEP_SETTINGS=1`. The compatible start will do without.

## What shows with the card in our own process

Everything we looked at, since 0.0.36 also what lies softly behind a window or a pane ([decisions.md](decisions.md), 0.0.36). From 0.0.31 to 0.0.35 it didn't. WebGL needs the full system's libraries, so only Safari can have it.

## Tried and left out

- **Icons** (`com.apple.iconservices`), kept the same way: nothing measurable on top, also not after the app starts early (1149 against 1135 ms, 8 starts each in turns, 0.0.34), though Terminal waits 36 ms for its icon. The list of apps was in this line too until 0.0.33: we had kept one of its two files, and the app started so late that the list was done by then.
- **Having Terminal's icon drawn before Terminal asks:** the icon service has only a placeholder that early.
- **macOS's disk mapped into the guest's memory** (`ROOT=memory`): launchd is 0.08 s faster and Terminal 0.2 s slower.
- **One, two or four readers** for the list: no difference, so the way through the disk is the limit, not the processors.
