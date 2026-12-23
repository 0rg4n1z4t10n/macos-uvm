# Ephemeral GitHub Actions runners

## Credentials

A GitHub App installed on the 0rg4n1z4t10n organization, with organization permission **Self-hosted runners: write**
(and repository **Administration: write** only if repo-level scale sets are wanted). Its private key lives in the
System keychain; `runners.yaml` holds the App ID and installation ID. A fine-grained token with the same permission
also works for testing.

## Configuration

`/Library/Application Support/uvm/runners.yaml`:

```yaml
github:
  url: https://github.com/0rg4n1z4t10n       # org, or https://github.com/<owner>/<repo>
  app: { id: 123456, installationId: 7890123, keychainItem: uvm.github-app }
scaleSets:
  - name: macos-uvm                           # the `runs-on` value
    runnerGroup: Default
    image: ghcr.io/0rg4n1z4t10n/macos-uvm/runner:27.2   # re-resolved to a digest every 6 hours
    cpus: 4
    memory: 8GiB
    warm: 1                                   # VMs kept booted, never used, not registered
    jobTimeout: 6h
reserve:
  builds: 0                                   # slots held back for image builds (0-2)
```

## Lifecycle

```
listener (actions/scaleset)                uvmd                              guest
  │ create/update scale set, maxRunners = 2 - reserve
  │ long-poll messages
  │ TotalAssignedJobs = n ───────────────▶ ensure n VMs (warm first)
  │                                         clone base, boot, wait hello.ready
  │ GenerateJitRunnerConfig(name=vm id) ──▶ agent.runner(jitConfig) ─────────▶ run.sh --jitconfig
  │                                                                           job runs, runner exits
  │                                         VM stopped and deleted ◀────────── exit frame
  │                                         refill warm pool
```

- Runner names are `uvm-<host>-<vm id>` so the GitHub UI shows which host ran a job.
- If a VM dies or the job passes `jobTimeout`, `uvmd` kills the VM and `uvm-runnerd` deletes the runner through the
  REST API (`DELETE /orgs/{org}/actions/runners/{id}`).
- On daemon start, leftover VMs from a crash are deleted and stale runners named for this host are removed.
- The image tag is re-resolved on a schedule; new warm VMs use the new digest, running jobs keep theirs.

## Keeping runners current

Ephemeral runners can't update themselves, and GitHub stops sending jobs to runners that are too old. The image
workflow rebuilds the runner image weekly and whenever `actions/runner` publishes a release, so a fresh digest is
always available. `uvm-runnerd` logs a warning when its image's runner version is older than the latest release.

## Security posture for a public repository

- Runner group "macos-uvm" restricted to selected repositories; public repositories allowed only explicitly.
- Repository setting: require approval for workflows from fork pull requests (all outside contributors).
- Each job gets a fresh VM with an isolated network that cannot reach the host's LAN; no host directories shared.
- No credentials in the image. The JIT config is single-use and only reaches the guest over vsock.

## Image builds on the same host

`images.yml` runs on a separate, long-lived host-level runner labelled `uvm-builder` that only accepts jobs from
`main` of this repository. Its `uvm build` asks `uvmd` for a slot, so builds and runner jobs never exceed two VMs.
While a build runs, `uvm-runnerd` lowers the scale set's capacity by one.
