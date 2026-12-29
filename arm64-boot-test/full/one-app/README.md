# One app out of all of macOS, without the desktop

Tried with 27.3.1 only. No system file is changed: launchd's own list of services that are switched off, on the user's Data volume, holds back what an app doesn't need.

1. `prepare.sh UID agents-kept.txt services-off.txt`, once, in the VM as root, **on a copy** of the user's disk, since the desktop doesn't come back on a disk prepared like this. Then a clean stop. It counts from the next start on.
2. `open.sh UID NAME` at every start, in the VM as root, as soon as the agent answers. `NAME` is what `open -a` takes, like `System Settings`. It ends with 0 once the app is in front.

`agents-kept.txt` lists the 27 agents of the user's session that stay, `services-off.txt` the 71 system services that go. Why, and what was measured: [full-macos.md](../../../docs/apple-silicon/full-macos.md#one-app-without-the-desktop).

`../quick-login.sh NAME PASSWORD`, run once in the VM before or after `prepare.sh`, makes the window about 0.4 s sooner. `--undo NAME PASSWORD` takes it back.
