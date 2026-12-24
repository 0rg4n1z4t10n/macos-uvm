A test app for Apple silicon Macs with macOS 15 or later. It isn't a release of uvm.

It starts Apple's virtual machine kernel directly and times each stage up to the first command answered inside it.

- **New since 0.0.5:** our own first process in the guest and a command answered over vsock, kernel and disk mapped in place of copied, a set
  of keys for each process, no 10 ms waits for Apple's settings, all times counted from the start of the tool.
- **Downloads:** about 335 MB from Apple's server, only after you press Download and Run, and only if 0.0.5's files are gone.
- **Disk:** about 560 MB in `~/Library/Caches/macos-uvm-boot-test`. Remove Files deletes it.
- **Time:** a few minutes, and at most 12 after the download.

The disk image contains no Apple files. Its README.md has the details and the optional signing step.
