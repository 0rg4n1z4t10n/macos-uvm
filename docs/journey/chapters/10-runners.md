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

## What isn't there yet

- The service that keeps such runners ready (`uvm-runner`) hasn't run a real job through the released package. That is planned for the release after 0.0.8.
- Jobs that need more of Apple's services (keychain, `hdiutil`, signing with a real certificate) must name them.
- The layer's git and gzip came from the test Mac. A layer for the public needs builds from source; the tools stream has them.

Sources: `runner/recovery/README.md` on `claude/project-thread-b2nk1c`, [runs.md](../runs.md).
