# uvm-runner: ephemeral GitHub Actions runners on macOS VMs

`uvm-runner` keeps up to two fresh macOS VMs registered with GitHub as
runners. Each VM takes exactly one job and is then thrown away, so every job
starts from the same clean image. It ships in the macos-uvm PKG next to `uvm`
and installs to `/usr/local/bin/uvm-runner`.

## How it works

For each runner slot, in a loop:

1. `uvm pull IMAGE` checks the image for updates (at most once an hour).
2. GitHub's just-in-time API registers a runner that may take one job
   (`generate-jitconfig`). There are no long-lived registration tokens.
3. The one-time config is written to a private folder that `uvm run --rm`
   shares read-only with a fresh APFS clone of the image (virtio-fs tag
   `uvm-runner`).
4. A hook in the image (installed by `guest/install-runner.sh`) watches for
   the config, runs `run.sh --jitconfig`, and powers the VM off when the job
   ends. It keeps watching rather than checking once at boot, so it also works
   when `uvm run` restores a VM from a saved state in a few seconds; it syncs
   the guest clock first, since a restored clock is as old as the saved state.
   Once GitHub shows the runner online, the host deletes the config file.
5. `uvm run --rm` deletes the clone. `uvm-runner` removes the registration if
   it is still there and starts the next VM.

A VM that does not come online within `bootTimeout`, outlives `maxLifetime`, or
keeps running after its job is stopped. An idle runner is replaced after
`recycleIdleAfter` so idle VMs pick up image updates; its registration is
removed first, so GitHub can't give it a job while it shuts down. At startup,
VMs and registrations left behind by a crash are removed. Names look like
`uvm-<host>-<pool>-<random>`, and cleanup only touches this host's names.

macOS runs at most two macOS VMs per Mac, so `maxVMs` is 1 or 2, and a VM you
start yourself with `uvm run` takes one of those two places.

## Why a LaunchAgent, not a root daemon

Virtualization.framework is not daemon-safe for macOS guests (it links AppKit,
and root daemons hit CryptoTokenKit errors), so `uvm-runner` runs as a
LaunchAgent in the CI user's login session. Turn on automatic login for that
user so the runners come back after a restart, and set the Mac to never sleep.
`uvm-runner doctor` checks both.

## Setting up a Mac

1. Install the macos-uvm PKG from the latest release.
2. Create a GitHub App for the organization (Settings > Developer settings >
   GitHub Apps), with no webhook and these permissions:
   - Organization runners: **Self-hosted runners: Read and write**
   - Repository runners instead: **Administration: Read and write**

   Install it on the organization, then generate and download a private key.
   A fine-grained personal access token with the same permission also works
   (`--app-id` left out).
3. Configure, store the key, check and start:

   ```sh
   uvm-runner init --org 0rg4n1z4t10n --image ghcr.io/0rg4n1z4t10n/macos-runner:latest --app-id 123456
   uvm-runner credentials set-app-key --file ~/Downloads/your-app.private-key.pem
   uvm-runner doctor
   uvm-runner service install
   uvm-runner status
   ```

4. Use the runners in a workflow:

   ```yaml
   jobs:
     build:
       runs-on: [self-hosted, macos-uvm]
   ```

## Building a runner image

Add the install script as a provisioning step of the image manifest:

```yaml
provision:
  - script: ../runner/guest/install-runner.sh
    env:
      RUNNER_USER: admin        # account that runs jobs
      RUNNER_VERSION: latest    # or a pinned version like 2.330.0
```

It downloads the GitHub Actions runner, verifies its checksum, and installs
and starts the runner hook. An image built this way still works
interactively: without a shared runner config the hook does nothing. Ephemeral runners can't update
themselves, so rebuild the image at least monthly to stay on a supported
runner version.

The hook starts the runner as a launchd job, the way the runner's own service
does. If the image logs `RUNNER_USER` in automatically, the job runs in that
GUI session (Simulator and UI tests). Otherwise it runs in a fresh security
session, so keychain-based code signing still works without a login.

To offer a fast minimal image and a desktop image side by side, give each its
own pool and label; the two pools share the Mac's two VMs:

```json
"pools": [
  { "name": "build",   "image": "ghcr.io/0rg4n1z4t10n/macos-build:latest",   "size": 1, "labels": ["macos-uvm", "macos-build"] },
  { "name": "desktop", "image": "ghcr.io/0rg4n1z4t10n/macos-desktop:latest", "size": 1, "labels": ["macos-uvm", "macos-desktop"] }
]
```

## Configuration

`~/Library/Application Support/macos-uvm/runner/config.json`:

```json
{
  "github": {
    "org": "0rg4n1z4t10n",
    "runnerGroup": "macOS VMs",
    "auth": "app",
    "appID": "123456"
  },
  "maxVMs": 2,
  "pools": [
    {
      "name": "default",
      "image": "ghcr.io/0rg4n1z4t10n/macos-runner:latest",
      "size": 2,
      "labels": ["macos-uvm", "xcode-16"],
      "cpus": 4,
      "memory": "8G",
      "maxLifetime": "24h",
      "bootTimeout": "5m",
      "recycleIdleAfter": "12h",
      "pullInterval": "1h"
    }
  ]
}
```

| Field | Default | Meaning |
| --- | --- | --- |
| `github.org` / `github.repo` | | Where runners register: an organization, or one `owner/name` repository. |
| `github.runnerGroup` | `Default` | Organization runner group. |
| `github.auth` | | `app` (GitHub App) or `token`. |
| `github.appID`, `github.installationID` | | App ID or client ID; the installation is looked up when omitted. |
| `github.apiURL` | `https://api.github.com` | For GitHub Enterprise Server. |
| `maxVMs` | `2` | VMs at once across all pools. |
| `hostID` | hostname | Short name for this Mac in runner and VM names. |
| `credentialStore` | `keychain` | `keychain` (login keychain) or `file`. |
| `uvmPath` | `/usr/local/bin/uvm` | The VM tool. |
| `pools[].size` | `1` | Runners kept ready from this pool. |
| `pools[].labels` | `["macos-uvm"]` | Labels jobs use in `runs-on`. |
| `pools[].cpus`, `pools[].memory`, `pools[].extraArgs` | uvm's | Passed to `uvm run`. |
| `pools[].workFolder` | `_work` | The runner's work folder. |

## Files

| Path | What |
| --- | --- |
| `~/Library/Application Support/macos-uvm/runner/config.json` | Configuration (0600). |
| Login keychain, service `dev.0rg4n1z4t10n.macos-uvm.runner` | GitHub App key or token. |
| `~/Library/Application Support/macos-uvm/runner/secrets/` | Credentials when `credentialStore` is `file` (0600). |
| `~/Library/Application Support/macos-uvm/runner/state/status.json` | What `uvm-runner status` shows. |
| `~/Library/Application Support/macos-uvm/runner/state/slots/` | One-time runner configs while VMs boot (0700). |
| `~/Library/Logs/macos-uvm/runner.log` | Service log. |
| `~/Library/Logs/macos-uvm/vms/` | One log per VM, last 50 per pool. |
| `~/Library/LaunchAgents/dev.0rg4n1z4t10n.macos-uvm.runner.plist` | The service. |

`UVM_RUNNER_HOME`, `UVM_RUNNER_CONFIG` and `UVM_RUNNER_LOGS` override these.

## Commands

```
uvm-runner init (--org ORG | --repo OWNER/NAME) --image IMAGE [--app-id ID] [flags]
uvm-runner credentials set-app-key --file key.pem | set-token | test | clear
uvm-runner service install | uninstall | restart
uvm-runner status [--json]
uvm-runner doctor
uvm-runner run            # foreground; what the LaunchAgent runs
uvm-runner cleanup        # remove leftovers while the service is stopped
uvm-runner config path | show | validate
```

Stopping the service (`service uninstall`, or logging out) removes every
registration, then stops every VM; a job that is running at that moment fails.

## Security notes for public repositories

- Put the runners in a runner group limited to selected repositories.
- Keep "Require approval for all outside collaborators" on for fork pull
  requests, so nobody can run code on your Mac by opening a pull request.
- Nothing from the host reaches the VM except the one-time runner config.
  Don't bake secrets into images; use Actions secrets.

## Development

```sh
cd runner
go test -race ./...
GOOS=darwin GOARCH=arm64 CGO_ENABLED=0 go build -ldflags "-X main.version=$(cat ../VERSION)" -o uvm-runner ./cmd/uvm-runner
```

The VM tool is only used through its command line, so everything here is
tested on Linux with fake `uvm` and fake GitHub servers.
