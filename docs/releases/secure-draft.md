## Security checks back on (draft)

- **`secure: true` and `uvm run --secure`:** a workload that needs the stock kernel's
  security checks builds with `secure: true` in uvm.yaml (`from: recovery` images). uvm
  then makes a second base for it on each Mac, beside the default one, and starts every VM
  of the image, and its build steps, with the checks on. `uvm run --secure` asks for them
  for one run.
- **On with it:** AMFI decides about each program as on a Mac, so a program whose code was
  changed is refused; System Integrity Protection, except its protection of system files;
  hashes for all of the shared library cache; libnetwork as Apple made it; Apple's limit on
  locked memory; the kernel's start code freed; no boot argument that turns a check off;
  amfid, trustd and dirhelper (and the services they need) run under Apple's launchd.
- **Still off:** SIP's protection of system files (uvm's own process 1 is signed ad hoc, and
  with that protection on the kernel refuses it); the system disk has no seal; Apple's
  signature on the kernel is not checked at each start, but once, on the recovery image
  (its chunklist and every chunk against Apple's signature), before the base is made, and a
  failed check makes no base; the kernel always starts at the same address; uvm's network
  entitlement stays, so that the VM has a network; the library cache carries uvm's signature
  in place of Apple's; tccd and securityd don't run.
- **Never fewer checks than asked for:** `uvm run --secure` on an image whose base wasn't
  made with `secure: true` stops before anything is cloned or started, and says how to get
  one (build the image with `secure: true`). An image built with `secure: true` whose boot
  files lack the base's mark is refused too.
- **Cost:** COST_FIGURE (VMM thread, GitHub Mac: first command 2.93 against 2.90 s, first web
  answer 0.67 against 0.58 s, about 30 MB more memory). A program signed by a developer
  takes about 3.7 s on its first run while amfid and trustd check it, 0.06 s after. The
  secure base takes about a minute to make, once per Mac (BASE_FIGURE).
- **Nothing to install:** making the secure base needs neither python3 nor make: launchd's
  job list is changed with plutil and awk, and Apple's signature is checked by uvm itself.
- **Every base is made again** after updating, once (its tools changed: hostfs keeps Apple's
  restricted mark on files, as SIP wants it on the library cache).
- Details, and what each check protects: `docs/boot-decisions.md`, "Protections that are
  off by default", "All at once".
