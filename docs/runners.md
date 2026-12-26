# Ephemeral GitHub Actions runners

The runner service is `uvm-runner` (Go, `runner/`), a per-user LaunchAgent in an auto-logged-in session. It never
links the VM code; it drives the `uvm` CLI. This page records the research findings and recommendations around it.

## Credentials

A GitHub App installed on the 0rg4n1z4t10n organization, with organization permission **Self-hosted runners: write**
(and repository **Administration: write** only for repository-level runners). The private key stays in the keychain.
A fine-grained token with the same permission also works for testing. App tokens are short-lived and scoped, so no
long-lived registration token exists anywhere.

## Lifecycle of one job

1. Keep up to two slots filled (fewer if a slot is reserved for image builds).
2. For a free slot: `POST /orgs/{org}/actions/runners/generate-jitconfig` with a unique name (`gha-<host>-<n>`), the
   runner group and labels. GitHub returns `encoded_jit_config`.
3. Write it to a fresh temporary directory and start
   `uvm run --rm --name gha-… -v <dir>:runner:ro IMAGE`.
4. In the guest, a LaunchDaemon reads `/Volumes/My Shared Files/runner/`, starts `run.sh --jitconfig …` as the runner
   user, and powers the VM off when the runner exits.
5. `uvm run` returns, the instance is deleted, the slot refills.
6. Watchdog: if a VM passes the job timeout or dies, `uvm stop --force` / `uvm rm -f`, then
   `DELETE /orgs/{org}/actions/runners/{id}` so no offline runner is left behind. On start, clean up leftovers whose
   names start with `gha-`.
7. Exit code 75 from `uvm run` means the two-VM limit was hit (for example by an interactive VM): back off and retry.

## Scaling options

- **Pre-provisioned JIT runners (v1):** always keep two registered, idle runners. Simple, and each still runs one job.
- **Runner scale sets (later):** GitHub's official Go client `actions/scaleset` (MIT, public preview) long-polls for
  demand (`statistics.TotalAssignedJobs`) and creates JIT runners only when jobs are waiting, reporting max capacity 2.
  Workflows then use `runs-on: <scale set name>`. This avoids idle registered runners and is the protocol Actions Runner
  Controller uses.
- **Fast start:** runners use the trimmed build-flavour image so a cold boot takes seconds instead of 20-30 s; jobs
  that need Simulator or UI tests use the desktop flavour. See [boot-time.md](boot-time.md). Optionally (the owner's
  call), one spare VM is cold-booted ahead of the next job and never used before it, as CircleCI does.

## Keeping runners current

Ephemeral runners run with updates off, and GitHub stops sending jobs to runners that are too far behind. The image
pipeline should rebuild the runner image weekly and whenever `actions/runner` publishes a release, and `uvm-runner`
should warn when its image's runner is out of date.

## Security posture for a public repository

- Put these runners in their own runner group, limited to selected repositories.
- Require approval for workflows from fork pull requests (all outside contributors).
- Each job gets a fresh VM; no host directories besides the read-only config share; no credentials baked into images.
- On macOS 26+, give each VM its own vmnet network and block guest access to the host's LAN.
