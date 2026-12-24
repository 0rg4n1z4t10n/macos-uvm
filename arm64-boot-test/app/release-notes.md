A test app for Apple silicon Macs with macOS 15 or later. It isn't a release of uvm.

It starts Apple's virtual machine kernel directly and times each stage up to macOS's first program.

- **Downloads:** about 335 MB from Apple's server, only after you press Download and Run.
- **Disk:** about 470 MB in `~/Library/Caches/macos-uvm-boot-test`. Remove Files deletes it.
- **Time:** a few minutes, and at most 12 after the download.
- **State:** the kernel reaches its first program under emulation. The app's own monitor hasn't run on a real Mac yet.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
