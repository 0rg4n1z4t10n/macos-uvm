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
   The image is the base plus the runner layer. The VM tool shares DIR as a read-only virtio-fs
   folder at `/Volumes/uvm-runner` (the shared folders release); process 1's disks service mounts the layer.
3. `uvm run` waits for the agent and runs the command over vsock. `uvm-run.sh` starts the Apple
   services the runner needs (below), copies the config into memory, deletes nothing on the host
   and runs `run-job.sh`, which hands the config to `run.sh --jitconfig` and the runner does
   exactly one job.
4. The command ends with the job. `uvm run` stops the VM and deletes its clone.
   uvm-runner removes the registration if GitHub hasn't already, and starts the next VM.

The config never touches the image or a log: it lives in the host's private folder, shared read-only
with the VM, and the guest's RAM, and both are gone when the VM is. With uvm-vmm's control
channel alone (no `-v`), the host can instead `uvmctl put - /private/var/run/uvm-runner/jitconfig`
from stdin; uvm-run.sh looks there too.

## The layer (disk named actions-runner)

| What | Why | Source, and whether we can publish it |
| --- | --- | --- |
| actions/runner, osx-x64, checksum checked | the runner | GitHub's release, MIT: yes |
| an ad hoc signed copy (actions-runner.adhoc) | fallback only, if Recovery's library validation refuses GitHub's own signatures even with amfid | done at layer build with `codesign -f -s -`; dropped if 019 shows the shipped copy runs |
| Node 24 from the runner's externals, as shipped | JavaScript actions; GitHub's Developer ID signed Node runs with amfid, trustd and dirhelper (control channel, live 199) | same |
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
| notifyd | not needed: live 199 ran GitHub's Node without it | no |
| securityd | SecTrust may read the system keychain through it | to measure |
| opendirectoryd | getpwuid for the runner's user name; .NET may fall back to $USER | to measure |
| configd | CFNetwork's system proxy lookup; a missing configd should mean "no proxy" at once | to measure |
| cfprefsd, logd | CFPreferences, os_log; both should degrade quietly | to measure |
| amfid, trustd, dirhelper | the base's launchd with exactly these runs GitHub's signed Node unchanged (live 199): first start 3.7 s after they start, then 0.06 s, ~30 MB; without dirhelper trustd ends itself every 10 s. Also covers what setup actions download | `KEEP='MobileFileIntegrity\|trustd\|dirhelper'` |
| mDNSResponder, diskarbitrationd | none: the base's dns and disks services do their jobs | certain |

Not needed by the runner: Node (bundles OpenSSL and its own CA list), git and curl (LibreSSL with
/etc/ssl/cert.pem), all of which run without launchd.

The image for runners keeps only these jobs (mkrecovery's `KEEP`, or the HFS base's job list
trimmed the same way), and uvm-run.sh hands over to launchd before starting the runner. The first
Mac boot measures each "to measure" row by adding one job at a time, and the cost of the hand-over.

## The test (one boot, after the Linux checks)

Live 019: base image with `KEEP='MobileFileIntegrity|trustd|dirhelper'`, the layer as a second disk,
then over vsock (runner/recovery/ci/vmtest3.sh):

1. Hand over to launchd with the three jobs; time it.
2. The runner as GitHub ships it: `Runner.Listener --version` and its Node, twice. If library
   validation refuses it, the same with the ad hoc copy, which then stays.
3. A job's steps without a registration: the repository tarball over the REST API (what
   actions/checkout does without git), a git clone, a Node action run as the runner runs one
   (inputs and GITHUB_OUTPUT), bash steps with sha256sum and gzip.
4. `config.sh` with a made-up token: GitHub's answer that the token is invalid is the furthest a
   runner gets without registering, and shows .NET's TLS, DNS and the trust store work.
5. `uvm-run.sh` with a config file that isn't a real one: it must find it, delete it, and stop at
   the runner's own check of the config.
6. Shut down from inside the VM and time until the VMM process is gone: the VM ends with the job.

A real job needs the registration credential (the repository secret), which is asked for only when
it is the last thing left to prove.
