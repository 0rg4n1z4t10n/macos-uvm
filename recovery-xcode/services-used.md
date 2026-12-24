# Recovery's own launchd services used by the Simulator

## What ran when nothing starts by itself (24 December, script 615)

On the base without firmware, `tools/demand.py` leaves 137 of Recovery's jobs
waiting to be asked for. After an iPhone's start and one try at the UI test (which
failed, see the README), `guest/census.sh` found these to have run. Processor
time is given from 10 s up. This list replaces the guesses below it where they
differ; what isn't in it wasn't asked for.

- Recovery's, for the whole system (47): `ReportCrash.Root` (613 s), `diagnosticd` (90 s), `syslogd` (75 s), `mobileassetd` (41 s), `lsd` (33 s), `sysmond` (23 s), `fseventsd` (19 s), `apsd` (18 s), `iconservices.iconservicesagent` (11 s), `mDNSResponder.reloaded`, `notifyd`, `secinitd`, `trustd`, `cfprefsd.xpc.daemon`, `tccd.system`, `diskarbitrationd`, `powerd`, `configd`, `runningboardd`, `authd`, `mDNSResponderHelper.reloaded`, `UserEventAgent-System`, `containermanagerd.system`, `securityd`, `storagekitd`, `remoted`, `coreservicesd`, `xpc.roleaccountd`, `backgroundtaskmanagementd`, `distnoted.xpc.daemon`, `MobileFileIntegrity`, `opendirectoryd`, `coreservices.launchservicesd`, `xpc.smd`, `audio.AudioComponentRegistrar`, `cvmsServ`, `diagnosticservicesd`, `trustdFileHelper`, `FileCoordination`, `iconservices.iconservicesd`, `CodeSigningHelper`, `pboard`, `bsd.dirhelper`, `fskit.fskit_helper`, `systemkeychain`, `filesystems.fskitd`, `audio.coreaudiod`.
- For the user the Simulator runs as (5): `CoreDevice.CoreDeviceService`, `containermanagerd`, `distnoted.xpc.agent`, `carboncore.csnameddata`, `CoreDevice.remotepairingd`.
- The Simulator's own: `CoreSimulator.simdiskimaged`, `CoreSimulator.SimDevice.B84C6E15-9D39-452B-9C34-DAEA79856398` (147 s), `CoreSimulator.CoreSimulatorService` (12 s), `CoreSimulator.SimulatorTrampoline`, `CoreSimulator.SimLaunchHost-x86`.

`audio.coreaudiod` and `CoreDevice.remotepairingd` failed and started again 17
and 16 times. `ReportCrash.Root` got stuck on one crashed program and used a
processor for 10 minutes, so it's left out since (`tools/drop.txt`).

## The first look, from launchd's log (23 December)

Source: `serial.txt`, macOS 15.8.3 Recovery VM, iOS 18.5 Simulator. Times are seconds since VM start. Anything not read directly from the log is marked *(inferred)*.

## How far to trust this

- launchd logs starts and **failed** lookups only. A successful lookup of a service that is already running leaves no line, so this log cannot show that a boot-time service is unused.
- launchd never names who started an on-demand service. Every "asked by" below is *(inferred)* from the lines just before the start.
- `Flushed N logs` (44 lines) does not look like loss: the launchd lines printed before it generally cover N, with old timestamps. They were buffered, so the first column can lag (by over 30 s around 500 s); use launchd's own timestamp for order. Every process launchd started has its complete start sequence.
- `Last log repeated N times` (211 lines, 3,886 messages) collapses repeats of the launchd line before it. Counts are "printed / with repeats"; the second number uses that reading *(inferred)*.
- Requestor names are cut to 15 characters: `com.apple.CoreS` = CoreSimulatorService, `SimulatorTrampo` = SimulatorTrampoline.
- Not covered: the Simulator was still at "Waiting on System App" at 975 s, no app or test ran, and the tools script was stopped at 760 s before `xcodebuild -version`. The runtime was a mounted volume with a ready-made cache, so the disk-image path was not used (`cryptexd` and `hdiejectd` never started).

## 1a. Host services started on demand after CoreSimulatorService (170.6 s)

| First start | Label | Process | Asked by *(all inferred)* | Verdict *(inferred)* |
|---|---|---|---|---|
| 175.3 | `com.apple.authd` | authd | simdiskimaged, 14 ms after it began its lookups | keep |
| 176.5 | `com.apple.storagekitd` | storagekitd | simdiskimaged, though authd began its lookups 81 ms before; CoreSimulator's binaries name storagekitd (README) | keep |
| 181.6 | `com.apple.secinitd` | secinitd | the sandboxed `fskit.msdos` extension, 60 ms after it started | goes with FSKit; test |
| 183.0 | `com.apple.fskit.fskit_helper` | fskit_helper | fskitd / its msdos extension | goes with FSKit; test |
| 184.8 | `com.apple.pboard` | pboard | SimulatorTrampoline (AppKit start) | keep until tested |
| 185.8 | `com.apple.systemkeychain` (socket) | systemkeychain | unclear: securityd or trustd during signature checks; then `bash[275]` and 5 `security` runs, exits after 67 s | test |
| 186.8 | `com.apple.iconservices.iconservicesagent` | iconservicesagent | SimulatorTrampoline (AppKit) | keep until tested |
| 197.1 | `com.apple.CodeSigningHelper` | CodeSigningHelper | launchservicesd, 73 ms after it began its lookups, while SimulatorTrampoline registered | keep |
| 198.8 | `com.apple.cvmsServ` | CVMServer | SimulatorTrampoline (OpenGL/OpenCL); also started in the README's full-macOS reference run | keep |
| 199.8 | `com.apple.distnoted.xpc.agent` (user/212) | distnoted | comes with the user/212 domain, which appears right after CVMServer starts | goes with cvmsServ |
| 201.2 | `com.apple.cvmsCompAgent_x86_64` (user/212) | CVMCompiler | CVMServer; exits at 814.7 | keep |
| 232.2 | `com.apple.PerfPowerTelemetryClientRegistrationService` | same | apsd, 120 ms after it began its lookups | Recovery noise |
| 269.4 | `com.apple.audio.coreaudiod` | coreaudiod | SimAudioProcessorService, 24 ms after its last failed lookup | wanted, but crash-loops (section 3) |
| 270.1 | `com.apple.distnoted.xpc.agent` (user/202) | distnoted | comes with the user/202 domain, right after coreaudiod starts | goes with coreaudiod |
| 273.6 | `com.apple.audio.AudioComponentRegistrar` | AudioComponentRegistrar | coreaudiod | goes with coreaudiod |
| 274.5 | `com.apple.ReportCrash.Root` | ReportCrash | coreaudiod's first abort | not needed; causes its own lookup storm |
| 397.6 | `com.apple.diagnosticd` (socket) | diagnosticd | unclear; starts while iOS daemons start, and in the README's reference run. 31.5 % CPU, 38.7 s CPU time at 777 s | test |
| 566.3 | `com.apple.logd_helper` | logd_helper | unclear, 1.7 s after a simctl exits | test |
| 591.9 | `com.apple.newsyslog` (xpc event) | newsyslog | a timer or event, not a request | Recovery noise |
| 690.3 | `com.apple.diagnosticservicesd` | diagnosticservicesd | ReportCrash, active in the same second | goes with ReportCrash |

No on-demand start can be tied to `xcrun` or `xcodebuild` (585-760 s).

Restarted, but first started earlier: `com.apple.filesystems.fskitd` at 138.1, 155.5, 165.5 and 191.0 s, each exiting after 11-30 s; it started `extensionkitservice` (179.7, 194.8), `fskit.msdos` (181.6) and `fskit.exfat` (199.3). Its first three starts precede the first simctl line, so this is probably disk probing by diskarbitrationd, not the Simulator *(inferred)*.

The Simulator's own services, not Recovery's: CoreSimulatorService 170.6, SimLaunchHost-x86 173.1, simdiskimaged 174.0 (submitted by CoreSimulatorService into `system`), SimulatorTrampoline 182.1, SimStreamProcessorService 267.0, SimRenderServer 267.7, SimAudioProcessorService 268.4, SimDevice (launchd_sim) 324.8.

## 1b. Started before the Simulator

| How | Services (first start) |
|---|---|
| At boot: speculative, system support or event publisher (124-129 s) | automation.trampoline (exits), fseventsd, configd, UserEventAgent-System, powerd, remoted, amfid, smd, logd, our init.sh, distnoted, sandboxd, diskarbitrationd, opendirectoryd, apsd, AppleCredentialManagerDaemon, kernelmanagerd, securityd, timed, KernelEventAgent, notifyd, launchservicesd, syslogd, dirhelper, usermanagerd, iconservicesd |
| On demand before our first command (130-138 s) | cfprefsd 130.1, backgroundtaskmanagementd 135.2, tccd 136.2, fskitd 138.1 |
| On demand while our setup script ran (140-163 s) | coreservicesd 141.6, containermanagerd_system 145.0, lsd 146.1, trustd 147.2, trustdFileHelper 150.3, runningboardd 150.5, mobileassetd 152.7, mDNSResponder 156.5, kernelmanager_helper 159.1, csnameddatad (user/0) 160.6, mDNSResponderHelper 161.0; distnoted (user/0, speculative) 160.5 |

launchd created the `user/0` domain at 157.9 s, right after lsd began its lookups and before simctl ran.

Boot-time services that show activity at a Simulator step, so probably used *(all inferred)*:

| Service | Sign in the log |
|---|---|
| diskarbitrationd | first `analyticsd` lookup at 174.7, 0.4 s after simdiskimaged starts |
| launchservicesd | state becomes running at 184.2, lookups at 197.1, both during SimulatorTrampoline's start |
| trustd | 155 `opendirectoryd.membership` lookups in all, dense at 185-231 s |
| tccd | first `analyticsd` lookup at 193.7 |
| securityd, opendirectoryd, cfprefsd, lsd, coreservicesd, notifyd, logd, distnoted | no direct sign; general dependencies |

Host CPU time at 777 s (`ps`): launchd 161 s, syslogd 39.7 s, diagnosticd 38.7 s, mDNSResponder 12.0 s, notifyd 4.0 s.

## 2a. Failed lookups by Simulator and Xcode processes

All are `error = 3: No such process`. No iOS daemon and no launchd_sim appears as requestor; their lookups go to launchd_sim, which does not log them here *(inferred)*.

| Name | Printed / with repeats | First | Requestors | Effect |
|---|---|---|---|---|
| `com.apple.system.opendirectoryd.libinfo` | 62 / 3,321 | 170.5 | xcodebuild 44 / 3,303, simctl 10, CoreSimulatorService, simdiskimaged, SimulatorTrampoline, SimStreamProcessor, SimRenderServer, SimAudioProcessor, simulator-trampoline, SimLaunchHost (1 each) | not fatal. Three xcodebuild processes (774, 808, 811) make about 1,100 each |
| `com.apple.windowserver.active` | 21 / 31 | 196.4 | SimulatorTrampoline, CoreSimulatorService, SimStreamProcessor, SimRenderServer, SimAudioProcessor (3 / 5 each), simctl 6 | not fatal: screenshots were written |
| `com.apple.windowserver` | 16 / 16 | 196.4 | the same five (2 each), simctl 6 | not fatal |
| `com.apple.analyticsd` | 13 / 13 | 191.2 | simctl 7, the same five and simulator-trampoline (1 each) | not fatal |
| `com.apple.metadata.mds` | 9 / 24 | 174.8 | CoreSimulatorService 5 / 13, simctl 3 / 6, simdiskimaged 1 / 5 | not fatal |
| `com.apple.dock.server` | 5 / 5 | 201.1 | SimulatorTrampoline, CoreSimulatorService, SimStreamProcessor, SimRenderServer, SimAudioProcessor | not fatal |
| `com.apple.cmio.registerassistantservice.system-extensions` | 1 | 269.3 | SimAudioProcessor | cmio is in `drop.txt` |
| `com.apple.tccd` (user/0) | 1 | 269.3 | SimAudioProcessor | the per-user tccd agent; only `tccd.system` runs |
| `com.apple.gputools.service.simulator` | 1 / 2 | 324.5 | CoreSimulatorService | device boot went on |
| `com.apple.gputools.GPUToolsAgentService.simulator` | 1 / 2 | 324.6 | CoreSimulatorService | same |
| `com.apple.gputools.agent.producer.sim` | 1 | 324.7 | CoreSimulatorService | same |
| `com.apple.fpsd.sim` | 1 | 324.7 | CoreSimulatorService | same |
| `com.apple.coreservices.lsuseractivity.simulatorsupport` | 1 | 324.7 | CoreSimulatorService | same |
| `com.apple.storekitservice.sim2host` | 1 | 324.7 | CoreSimulatorService | same |
| `com.apple.FileProvider.sim2host` | 1 | 324.8 | CoreSimulatorService | same |

opendirectoryd itself runs from 125.9 s; only its `libinfo` and `membership` names are missing.

## 2b. Failed lookups by services working for the Simulator *(link inferred)*

| Name | Printed / with repeats | First | Requestors |
|---|---|---|---|
| `com.apple.audio.SandboxHelper` (coreaudiod's own domain) | 17 / 17 | 274.1 | coreaudiod, once in each run, just before each abort |
| `com.apple.system.opendirectoryd.libinfo` | 17 / 34; 1 / 4; 1; 2 / 3; 1 | 179.0 | coreaudiod; AudioComponentRegistrar; storagekitd; secinitd; iconservicesagent |
| `com.apple.system.opendirectoryd.membership` | 17 | 272.0 | coreaudiod's helpers (`com.apple.audio`) |
| `com.apple.analyticsd` | 17; 1 each | 174.7 | coreaudiod's helpers; diskarbitrationd, authd, secinitd, launchservicesd, iconservicesagent |
| `com.apple.cache_delete` (user/0) | 2 / 3 | 210.2 | storagekitd |
| `com.apple.windowserver.active` | 2 / 3 | 210.1 | storagekitd |
| `com.apple.cvmsCompAgent3600_x86_64` (user/212) | 2 / 2 | 200.3 | CVMServer; `cvmsCompAgent_x86_64` then starts |

Denied by the sandbox, not missing: iconservicesagent for `tccd.system`, `windowserver` and `windowserver.active` (197.6-197.8 s).

## 2c. Recovery's own noise

| Name | Printed / with repeats | First | Requestors |
|---|---|---|---|
| `com.apple.bird` | 43 / 336 | 276.9 | ReportCrash |
| `com.apple.system.opendirectoryd.libinfo` | 80 / 159 | 160.3 | xpcproxy, at nearly every process start (both sides) |
| same | 22 / 29; 2 / 5; 1 | 127.8 | our shell's bash; ls; sw_vers |
| same | about 1-6 each | 129.8 | dirhelper, timed, remoted, cfprefsd, iconservicesd, kernelmanagerd, kernelmanager_helper, configd, apsd, tccd, fskitd, coreservicesd, sandboxd, powerd, lsd, diskarbitrationd, containermanagerd, trustdFileHelper, trustd, runningboardd, mobileassetd, mDNSResponder, mDNSResponderHelper, UserEventAgent, security, securityd, ReportCrash, diagnosticservicesd |
| `com.apple.system.opendirectoryd.membership` | 37 / 155; 96 / 101; 8 / 9; 1; 1 | 125.4 | trustd; xpcproxy; dirhelper; mDNSResponder; diagnosticservicesd |
| `com.apple.biome.access.system` | 29 / 72 | 694.2 | ReportCrash |
| `com.apple.analyticsd` | 1 each, security 5 | 130.4 | fseventsd, timed, securityd, apsd, kernelmanagerd, kernelmanager_helper, powerd, mDNSResponder, mDNSResponderHelper, lsd, trustd, systemkeychain, tccd, mobileassetd, security, ReportCrash |
| `com.apple.securityd.systemkeychain`; `com.apple.securityd.xpc` | 5 / 14; 1 | 230.5 | apsd |
| `com.apple.osanalytics.osanalyticshelper` | 6 / 6 | 692.4 | ReportCrash (osanalytics is in `drop.txt`) |
| `com.apple.metadata.mds`; `com.apple.coresymbolicationd` | 2 / 3; 1 | 277.3 | ReportCrash |
| `com.apple.iohideventsystem` | 2 / 8 | 129.1 | logd, powerd |
| `com.apple.windowserver.active`; `com.apple.windowserver` | 6 / 6; 2 / 2 | 147.5 | UserEventAgent, apsd; UserEventAgent |
| `com.apple.usymptomsd`; `com.apple.webcontentfilter.dns` | 3 / 6; 1 | 168.3 | mDNSResponder |
| `com.apple.nehelper` | 5 / 6 | 168.4 | mDNSResponder, mobileassetd |
| `com.apple.nsurlsessiond` | 5 / 5 | 222.2 | mobileassetd, trustd |
| `com.apple.networkd_privileged` | 2 / 4 | 151.1 | configd |
| `com.apple.softwareupdated` | 1 / 2 | 222.7 | mobileassetd (softwareupdate is in `drop.txt`) |
| `com.apple.AppSSO.service-xpc` | 2 / 2 | 224.8 | mobileassetd, apsd |
| `com.apple.aslmanager` | 2 / 2 | 128.4 | syslogd |
| `commcenter.xpc`, `duetactivityscheduler` | 1 each | 131.1 | UserEventAgent |
| `powerexperienced.resourceusage`, `coreduetd.context`, `OSIntelligence`, `coreduetd.knowledge` (1 / 2) | 1 each | 141.8 | powerd |
| `security.syspolicy.exec`; `appinstalld`; `backupd.xpc`, `powerlog.plxpclogger.xpc` | 1 each | 143.0 | tccd; lsd; apsd |

## 3. Crashes

| Process | Count | Period | What the log shows | Likely cause |
|---|---|---|---|---|
| coreaudiod | 17 of 17 runs end in SIGABRT sent by itself ("crashed 17 times in a row") | 274.2-1001.0 s | each run fails to find `com.apple.audio.SandboxHelper` 0.08-0.69 s before aborting; launchd's retry delay grows to 638 s | that missing helper *(inferred; no crash report in the log)*. It is looked up in coreaudiod's own domain, so probably an XPC service bundled with the audio framework, not a launchd job *(inferred)* |

What each coreaudiod run costs: 3 `Core-Audio-Driver-Service` processes (51 in all, clean exits) and 1 `DriverHelper` (17, killed by launchd when coreaudiod dies), plus ReportCrash's lookups.

Not crashes: `extensionkitservice`, `fskit.msdos` and `fskit.exfat` were killed because fskitd, their parent, had exited.

iOS side: launchd_sim logs one "assertion failed" (346.2 s) and keeps running; `com.apple.tipsd` reports a missing executable (458.4 s); 25 "launchd has not fixed mobile/tmp" errors from 346.0 s.
