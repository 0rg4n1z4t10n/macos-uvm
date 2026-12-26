# 10. A real GitHub Actions job in our VM

The project's main goal: throwaway runners. 23 December 20:00 to 25 December 18:46 UTC.

## The plan

One VM for each job. The Mac asks GitHub for a configuration that is good for one job, puts it into the VM, the runner program there takes the job, and the VM is thrown away. No lasting credential enters the VM.

## What recovery lacked

1. **Libraries: none.** The runner, its Node and git need 164 to 176 system libraries; recovery has them all.
2. **Commands:** git, gzip, `shasum`, `sudo`, `du`, `zip`. In the layer.
3. **Name lookups**: our own small service.
4. **The runner was refused.** Its .NET parts carry signatures of different makers, and recovery insists on one. Signing everything anew on the Mac was the first way round. With the code signing driver off, GitHub's files run as they come.
5. **No connection to GitHub:** "The SSL connection could not be established". .NET asks macOS's certificate service, and only programs started by `launchd` can reach that. So the job runs as a job of `launchd`, with three of Apple's services: `securityd`, `trustd` and `dirhelper`. It then reached GitHub (`026.log` on 51728691260-runner, 25 December 06:18).

## The last hour

What was left was a real job, and the owner added a token for this repository only.

| Try | What happened |
|---|---|
| 51803286909 | GitHub answered 403. The token was right, but waited for the organization's approval |
| 51827648494 | The VM had no job folder: a disk mount had failed silently while the image was made |
| 51828821245 | "Permission denied": a file mode that our own script had set |
| **51829880629**, 18:38 | **The job ran and succeeded** |

The job's own log (51830546588) says macOS 15.8.3 with `launchd` as process 1, checked out a repository, set up Node 22 and spoke to GitHub's API.

**Time: 2 min 17 s from asked for to done.** The VM took its first command after 8 s; the runner listened 25 s after the request. The largest part, 49 s, was Node being copied into the runner's tool folder on the layer's disk. No runner was left registered.

## Through the package itself

The first job was started by our test script. On 26 December at 00:51 the installed package did it alone (51871415498): `uvm-runner` fetched the runner image from the registry, asked GitHub for a one-time configuration, started a VM and threw it away. **28 s from the VM's start to its end**, for a small job without Node.

- **The network needs no administrator rights any more.** Apple's own needs root. With it the VMM runs as root, and uvm, which runs as the user, couldn't reach its own VM: "guest vsock not reachable" for 600 s (51848026467). The VM's network card now ends in a small program that runs as the user and refuses every address of the Mac and of the home network.
- **One-time configuration:** a small disk, made at the start, readable only by the user, deleted with the VM. Each VM writes to its own copy of the layer, so jobs share nothing.
- **Five tries before the image was right:** a fault in our start program, then tools that recovery lacks (`ifconfig`, `openssl`) and our scripts had taken for granted.
- **The job passed, and the test still failed:** it began and ended between two looks at GitHub, so `uvm-runner` thought the VM had never come online. The counting is changed in 0.0.9, not seen with a real job since.

## What isn't there yet

- A long run of many jobs, and several VMs in turn, through the released package.
- Jobs that need more of Apple's services (keychain, `hdiutil`, signing with a real certificate) must name them.
- The first job's git and gzip came from the test Mac. The public image holds none of them: it is built in the VM from GitHub's runner as it ships, 5,085 files, 285 MB.

Sources: `runner/recovery/README.md` on `claude/project-thread-b2nk1c`, [runs.md](../runs.md).
