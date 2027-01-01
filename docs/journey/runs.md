# The runs that matter, and their key lines

Taken on 25 December 2026 from the log branches `vmm-logs/<run>-<name>` and from GitHub's job logs. Only lines that our own scripts wrote are quoted, shortened where three dots stand.
All timed starts are in [data/rows.tsv](data/rows.tsv), all runs in [data/runs.tsv](data/runs.tsv).

## Before our own VMM could start macOS

| Run | What it showed |
|---|---|
| 51347896033 | edk2's serial driver under Apple's framework: stock 0 bytes to the host, changed 106 bytes and input read back |
| 51356269513 | the reviewed series of the same fix, the same result |
| 51384709610 | macOS 15 recovery's graphical screen in our VMM after about 132 s, with pictures `at030-…png` to `at150-…png` on the log branch |

## The first shells

51446616445-live, `018.log`: our program as launchd's job, and started early from recovery's last boot script. One start each.

```
== quiet: … uvm init 87.652 s … 88.831 UVM-SHELL ready
== early: … uvm init 60.268 s … 60.716 UVM-SHELL ready
```

51470727310-live, `028.log`: with Apple's launchd running only our job (`base`): shell after 47.745 s, first command answered 9 s later. With our own process 1: shell after 35.0 s.

## Kernel messages, firmware, library cache

51507746677-live, `117.log`, seconds: firmware, kernel, process 1, init, shell.

```
ROW plain-a 9.45 18.09 27.05 31.70 32.20
ROW quiet-b 9.16 - - 28.02 28.46
ROW plain-c 7.74 15.03 22.88 26.82 27.38
ROW quiet-c 7.52 - - 23.50 23.94
ROW quiet-a 7.65 - - 22.45 22.81
ROW plain-b 16.05 29.91 39.88 45.34 46.92
```

51528037137-live, `119.log`: everything together (`all`) against the silent serial line alone (`quiet`). `fw-4` was faster than any `all`, so the spread is as large as the gain.

```
ROW quiet-1 … 34.60    ROW all-1 … 22.33
ROW quiet-2 … 29.35    ROW all-2 … 21.25
ROW quiet-3 … 30.22    ROW all-3 … 21.87
ROW fw-4 … 18.76       ROW dyld-2 … 68.80
```

51498685485-kernel, `106.log`: our own unchanged kernel against Apple's, both through firmware, three rounds. One start of Apple's took 60.7 s without a known reason.

```
ROW own-a … 43.1   ROW apple-a … 43.6
ROW own-b … 40.7   ROW apple-b … 43.6
ROW own-c … 41.9   ROW apple-c … 60.7
```

## The direct boot

51484438707-kboot, `003.log`: a VM started from a copy of memory. 13.1 of the 38.1 s went into loading 3 GB.

```
ROW kload     13.1 13.1 28.2 36.7 38.1 vsock 38.8
ROW pid1-ref  10.8 23.9 33.4 41.6 42.2 vsock 42.7
```

51527756360-kernel, `304.log`: our own kernel without firmware, first time to a shell, with tracing on both sides.

```
ROW kcboot-trace   1.1 1.1 10.7 27.1 27.5 vsock 28.2
ROW bootefi-trace  9.6 19.9 39.6 57.0 57.4 vsock 57.9
```

The same run, `306.log`: Apple's kernel, same loader, stops before process 1 (`ROW d-apple-0 0.8 0.8 - - -`).

51534223624-kboot, `042.log`, one hour later, with a machine ID and an empty settings store: `ROW kcboot-built 0.7 0.7 9.5 15.8 16.3 vsock 16.8`.

51542450532-kernel, `412.log`: five rounds, our kernel, direct against the best firmware path. `firmware-2` never answered.

```
direct    8.87 8.39 7.69 8.01 7.92
firmware  27.71 -    18.77 18.07 18.27
```

51549538809-kernel, `440.log`: Apple's kernel as shipped `9.87 10.26 10.76 10.04 10.45`, with chosen drivers `11.50 9.65 9.37 8.95 9.58`, ours `8.12 8.16 - 9.17 9.91`.

51554522371-kboot, `047.log`: timers and memory layout, `8.90 8.95 8.20 9.70 8.98`.

## Cuts, each in turns with what was there before

| Log | With | Without |
|---|---|---|
| `061.log` on 51582079753-kboot, less memory set up at the start, 4 GB | 6.04 6.38 | 7.80 8.25 |
| `007.log` on 51597726132-hostbase, HFS+ against APFS | 3.58 3.52 3.52 3.85 3.50 4.01 | 3.97 3.96 3.94 3.85 3.90 3.78 |
| `071.log` on 51600046191-kboot, everything against the defaults of the day | 4.08 4.35 4.12 3.61 | 5.43 5.04 6.27 6.34 |
| `071.log` on 51601790695-kboot, the same on a second Mac | 4.60 4.49 4.22 6.20 | 7.66 6.09 6.35 7.81 |
| `505.log` and `505-lost3.log` on 51620132560-kernel, 132 drivers left out | 3.29 6.61 3.21 3.28 3.74 3.62 4.39 | 6.88 5.56 4.89 4.60 4.82 6.08 5.31 |
| `509.log` on 51641235054-kernel, the first starts under 2.5 s | 1.92 1.99 | 3.32 |
| `096.log` on 51667413330-kboot, fewer buffer headers | 1.77 1.79 1.78 1.79 | 1.96 1.96 1.93 1.92 |
| `100.log` on 51689845087-kboot, six small cuts | 2.61 2.44 3.02 3.46 2.81 | 2.90 5.38 4.91 3.29 3.18 |
| `554.log` on 51785132709-kernel, memory in 2 MB pages, slow Mac | 1.76 1.91 2.60 1.49 1.76 6.43 1.74 | 4.37 5.08 10.85 3.43 4.73 2.83 2.20 |

Plain defaults: `092.log` on 51660402005-kboot `3.03 2.44 2.27 2.46 3.77`, `106.log` on 51711202870-kboot `2.18 2.01 1.59 1.61 2.06` (from the VMM's start; from the start command 2.23 2.07 1.62 1.65 2.11).

## Lost Macs

51544570957-hosts, `201.log`: a program of about 300 lines that only creates and removes VMs, maps memory and creates processors. The log ends at half of the third step, and the Mac never answered again.

```
08:38:02 vm    200 of 200, 0 failed, 1.9 ms each
08:38:08 map   200 of 200, 0 failed, 5.2 ms each
08:38:14 vcpu  100 of 200, 0 failed, 3.2 ms each
```

## The round trip that gates a release

`recovery-test.txt` on the branches `<run>-vmm` and `<run>-vmm-26` (a Mac with macOS 26). Counted from the PASS and FAIL lines.

| Run | For | Passed, failed | Fresh build, cached, push, pull |
|---|---|---|---|
| 51653957331 | 0.0.5 | our start program refused uvm's arguments | |
| 51661592863 | 0.0.5 | stop didn't work | 170 s, 18 s (report) |
| 51676374937 | 0.0.5 | 8, 4 | 219 s, 13.6 s |
| 51692403391 | 0.0.5 | 5, 2: the first build failed once in `hdiutil` | |
| **51699883635** | **0.0.5** | **20, 0** | 178.6 s, 28.7 s, 8.1 s, 96.0 s |
| 51717900830, 51723228970, 51730550677 | 0.0.6 | 5, 2 each: small layers had "no mountable file systems" | |
| 51745171868, 51757930769 | 0.0.6, macOS 15 and 26 | 23, 2 each: two lines never reached the test | 60.5 s, 30.8 s, 13.8 s, 89.3 s on 15 |
| 51790346079, 51817111031 | 0.0.7 | 40, 1 and 41, 1 on both: faults of the test | 30.2 s, 13.5 s, 10.4 s, 104.4 s on 15 |
| **51832348407** | **0.0.8** | **48, 0 on both** | 18.3 s, 7.0 s, 10.4 s, 117.9 s on 15 |

Fresh builds got faster partly because later tests made the base in an earlier step. Release runs: 51709850428 (0.0.5), 51807011507 (0.0.6), 51826901296 (0.0.7), 51836127117 (0.0.8).

## A real job in our VM

51829880629-runner, `024.log`, on 25 December, and GitHub's own log of the job (run 51830546588):

```
18:38:47 job asked for; VM command starts
ROW runner-job … 7.89 7.96
2026-12-25 18:39:12Z: Listening for Jobs
2026-12-25 18:39:14Z: Running job: probe
18:39:28 on localhost: 24.6.0 x86_64, macOS 15.8.3 (24H241)
18:39:28 process 1: /sbin/launchd.apple
18:39:35 checkout done with git 2.39.5
18:39:43 to 18:39:53 Node 22.24.0 unpacked
18:39:53 to 18:40:42 Node put into the tool cache
18:40:44 API reached: 200
2026-12-25 18:41:04Z: Job probe completed with result: Succeeded
-- the job's VM command ended after 139 s
-- runners still registered with uvm-51829880629-20355: 0
```

The attempts before it: 51803286909 (GitHub refused to register a runner: the token still waited for the organization's approval), 51827648494 (a disk mount failed silently while the image was made), 51828821245 (a file mode set by our own script).

## A real job through uvm-runner

51871415498, 26 December, job "uvm-runner on the installed PKG":

```
PASS: the runner image pulls from GHCR, base and services made here (286 s)
00:51:10.404Z "VM started"
00:51:30.7 Current runner version: '2.339.1', Machine name: 'localhost'
00:51:32.1 uname: Darwin localhost 24.6.0 ... RELEASE_X86_64 x86_64
00:51:32.2 job ran in the VM
00:51:38.299Z "VM finished" ran_job=false lifetime=28s
PASS: the job ran in a uvm VM and passed
FAIL: uvm-runner saw it run a job
PASS: no runner of this run is left on GitHub (0)
PASS: no VM is left
```

The run as a whole counts as failed for that one line: the job began and ended between two of uvm-runner's looks at GitHub, so it took the VM for one that never came online. 0.0.9 changes the counting; that change hasn't been seen with a real job yet.
