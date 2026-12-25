# The key store: what Web Browser and Safari wait for

2026-12-25. The key store opens since 22:31 UTC, under emulation; the apps are being tried.

- **Seen:** apps in a sandbox start and never show a window. Terminal and Disk Utility have no sandbox and aren't affected.
- **The chain, read from where each program stands:** the app waits for `secinitd`, that for `containermanagerd`, that for the driver of the key store, and
  that for a storage called `AppleNVMeEAN`, without a time limit. This VM has no such storage.
- **Didn't help:** taking the promise of that storage out of the device tree.
- **Half a cure:** with the wait skipped the key store gets ready at once, but then process 1 loops for ever in `AppleImage4`'s
  "ignition", early in the start. A key store that is ready too soon is as bad as one that never is.
- **Second try, wrong too:** the wait kept, but with an end after a while. The driver then panics: "Failed to find NVMeEAN service" (25 December, 22:21 UTC, under emulation). It never
  expects to go without.
- **Third try, right:** the driver's own "load" sleeps for a while, then says that nothing is stored; its "save" says that all went well. Process 1 passed its place 40 s into the slow
  emulated start, the driver went on at 63 s, made new keys, and from then on answered: a program opened it in 15 ms and got the lock state in 65. On a real Mac the sleep is 2.5 s.
- **Proof that it was the only obstacle:** at 23:53 UTC Web Browser opened its first window ever in this VM, under emulation, about 4 to 6 minutes after its start. Its container was made, WebKit's helper
  ran, 985,770 of 1,024,000 points of the screen weren't black, and the app sat in its usual wait for events. Nothing else had to be given to it.
- **Looks like a hang, isn't one:** three tries before had asked too early and found no window. Where each program stood showed that it was still loading.
