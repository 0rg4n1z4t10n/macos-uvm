## Pick the macOS an image runs: `from: recovery:15.0`

Everything in the `from: host` release, plus a choice of macOS for Intel images.

### New

- **`from: recovery:VERSION`** takes any macOS from 11.0.1 to 26, whatever the Mac itself runs:
  - `recovery:15` takes the newest macOS 15 that this uvm knows.
  - `recovery:15.0` takes exactly 15.0.
  - `recovery:24A335` takes that build.
- **Nothing else is taken silently.** A version that isn't there is refused before anything is downloaded, and the
  message names the nearest ones uvm can get. Before this release `recovery:15` took whichever 15 Apple's recovery
  service offered that day.
- **It comes from Apple.** uvm reads the recovery system, 0.7 to 1.5 GB, out of Apple's own update for that version
  and checks it against Apple's signature and the SHA-256 in uvm's list. If the Mac's own Recovery volume or uvm's cache
  has that version, nothing is downloaded.
- **Pulled images find their macOS.** An image names the SHA-256 of the recovery it was built on. If that is one of
  the versions in uvm's list, `uvm pull` fetches exactly it from Apple, also on a Mac with another macOS.

### Limits

- 10.8 to 10.15 start in our tests but aren't in uvm yet.
- The list is part of uvm, so a macOS that Apple releases later needs a newer uvm, or a Mac that runs it
  (`from: recovery`).
- The first build on a version makes its base once, as before, after the download. Each version's base is kept in
  uvm's cache folder.
- Intel only.
