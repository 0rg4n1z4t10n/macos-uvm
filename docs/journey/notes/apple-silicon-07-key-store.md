# The key store: why Web Browser and Safari don't open yet

2026-12-25, open.

- **Seen:** apps in a sandbox start and never show a window. Terminal and Disk Utility have no sandbox and aren't affected.
- **The chain, read from where each program stands:** the app waits for `secinitd`, that for `containermanagerd`, that for the driver of the key store, and
  that for a storage called `AppleNVMeEAN`, without a time limit. This VM has no such storage.
- **Didn't help:** taking the promise of that storage out of the device tree.
- **Half a cure:** with the wait skipped the key store gets ready at once, but then process 1 loops for ever in `AppleImage4`'s
  "ignition", early in the start. A key store that is ready too soon is as bad as one that never is.
- **Second try, wrong too:** the wait kept, but with an end after a while. The driver then panics: "Failed to find NVMeEAN service" (25 December, 22:21 UTC, under emulation). It never
  expects to go without.
- **Being tried:** the driver's own "load" sleeps 2.5 s, then says that nothing is stored; its "save" says that all went well. By then process 1 is long past the place where it stopped.
