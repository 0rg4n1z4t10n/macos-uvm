# The runner as a layer on the fast-boot base

The base (vmm/guest, vmm/recovery on claude/guest-init-zojnqy) is Apple's recovery system with our
process 1, which runs four services of ours: the agent (commands over vsock), net, dns and disks
(mounts layer disks under /Volumes by name). None of Apple's services run until something asks:
`kill -USR1 1` hands process 1 over to Apple's launchd, with the job list the image keeps, and
`launchctl bootstrap` adds a single job later. The runner is a second disk on top of that base.

## One job, end to end

1. uvm-runner registers a just-in-time runner with GitHub on the host and writes the one-time
   config into a private folder (0700), as it does now.
2. It runs `uvm run --rm --name N -v DIR:uvm-runner:ro IMAGE -- /Volumes/actions-runner/uvm-run.sh`.
   The image is the base plus the runner layer. The VM tool attaches DIR as a small read-only disk
   (done on claude/project-thread-nnsngh); process 1's disks service mounts both layers.
3. `uvm run` waits for the agent and runs the command over vsock. `uvm-run.sh` starts the Apple
   services the runner needs (below), copies the config into memory, deletes nothing on the host
   and runs `run-job.sh`, which hands the config to `run.sh --jitconfig` and the runner does
   exactly one job.
4. The command ends with the job. `uvm run` stops the VM, deletes its clone and the config disk.
   uvm-runner removes the registration if GitHub hasn't already, and starts the next VM.

The config never touches the image or a log: it lives in the host's private folder, the per-VM
config disk and the guest's RAM, and all three are gone when the VM is. With uvm-vmm's control
channel alone (no `-v`), the host can instead `uvmctl put - /private/var/run/uvm-runner/jitconfig`
from stdin; uvm-run.sh looks there too.

## The layer (disk named actions-runner)

| What | Why | Source, and whether we can publish it |
| --- | --- | --- |
| actions/runner, osx-x64, checksum checked | the runner | GitHub's release, MIT: yes |
| its programs and libraries signed again ad hoc | Recovery enforces library validation; ad hoc everywhere also means no amfid | done at layer build with `codesign -f -s -` |
| Node 24 from the runner's externals, ad hoc | JavaScript actions; Developer ID signed Node is killed without amfid | same |
| git | checkout, most workflows | today the CI Mac's Command Line Tools (experiments only); to publish: our own build from git's source, ad hoc signed, relocatable |
| gzip, zstd | workflow scripts; actions/cache uses zstd when present | own builds from source to publish; today the CI Mac's gzip |
| shasum, sha256sum | Recovery's Perl lacks the modules /usr/bin/shasum needs | ours, on Node |
| sudo | workflows written for hosted runners call it; everything already runs as root | ours, a stand-in |
| runner-env.sh, run-job.sh, uvm-run.sh | environment (root, HOME and work folder on the layer), one job, the entry point | ours |

The runner, its home, temporary files and `_work` are on the layer disk, which is writable per VM
(the VM tool clones it with the image). Nothing is written to the base.

## Apple services the runner needs beyond the base

| Service | Needed by | Confidence |
| --- | --- | --- |
| trustd (and trustdFileHelper) | the runner is .NET, and .NET on macOS checks TLS certificates only through Security.framework, which asks trustd. Without it the runner can't reach GitHub at all | certain |
| notifyd | Security.framework and CoreFoundation post and wait for notifications; amfid asked for it in live 165 | likely |
| securityd | SecTrust may read the system keychain through it | to measure |
| opendirectoryd | getpwuid for the runner's user name; .NET may fall back to $USER | to measure |
| configd | CFNetwork's system proxy lookup; a missing configd should mean "no proxy" at once | to measure |
| cfprefsd, logd | CFPreferences, os_log; both should degrade quietly | to measure |
| amfid | not the runner itself (everything on the layer is ad hoc). Real jobs run programs we don't sign: Node, Go or Python that setup actions download, Developer ID signed tools, binaries a job builds. Those need amfid, and amfid needs services of its own | measured in 019: start time and its needs |
| mDNSResponder, diskarbitrationd | none: the base's dns and disks services do their jobs | certain |

Not needed by the runner: Node (bundles OpenSSL and its own CA list), git and curl (LibreSSL with
/etc/ssl/cert.pem), all of which run without launchd.

The image for runners keeps only these jobs (mkrecovery's `KEEP`, or the HFS base's job list
trimmed the same way), and uvm-run.sh hands over to launchd before starting the runner. The first
Mac boot measures each "to measure" row by adding one job at a time, and the cost of the hand-over.

## The test (one boot, after the Linux checks)

Live 019: base image with `KEEP='trustd|notifyd'`, the layer as a second disk, then over vsock:

1. Without launchd: the layer is mounted; Node, git, a clone over HTTPS, `Runner.Listener --version`
   (shows the ad hoc signatures pass library validation with AMFI on).
2. `config.sh` with a made-up token, still without launchd: expected to fail at TLS (shows trustd is needed).
3. Hand over to launchd; time until trustd answers.
4. `config.sh` with the made-up token again: GitHub's answer that the token is invalid is the
   furthest a runner gets without registering, and shows .NET's TLS, DNS and the trust store work.
5. Add securityd, opendirectoryd, configd, cfprefsd one at a time only if step 4 fails or stalls,
   and record which one unblocked it.
6. A Developer ID signed Node (GitHub's own, kept unsigned by us on the layer) at each stage:
   without launchd, with trustd and notifyd, then with amfid added, timed, then adding logd,
   configd, securityd, opendirectoryd one at a time until it runs. The runner flavour's job list
   follows from what was needed.
7. `uvm-run.sh` with a config file that isn't a real one: it must find it, delete it, and stop at
   the runner's own check of the config.

A real job needs the registration credential (the repository secret), which is asked for only when
it is the last thing left to prove.
