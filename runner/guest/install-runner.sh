#!/bin/bash
# install-runner.sh: turns a macOS image into an ephemeral GitHub Actions runner.
#
# Run it as a provisioning step of an image manifest, for example:
#
#   provision:
#     - script: ../runner/guest/install-runner.sh
#       env: { RUNNER_USER: admin }
#
# It installs the GitHub Actions runner and a boot hook. At boot the hook looks
# for a one-time runner config that uvm-runner shares from the host
# (/Volumes/My Shared Files/uvm-runner/jitconfig). If it finds one it runs
# exactly one job and powers the VM off. If there is none, as when you start
# the image yourself with `uvm run`, it does nothing.
#
# Settings (environment variables):
#   RUNNER_USER     account that runs jobs (default: admin)
#   RUNNER_VERSION  actions/runner version like 2.330.0, or "latest" (default)
#   RUNNER_SHA256   expected SHA-256 of the runner archive (default: taken from
#                   the release notes; the install stops if it can't be checked)
#   RUNNER_DIR      install directory (default: /Users/$RUNNER_USER/actions-runner)
#   SHARE_TAG       virtio-fs tag uvm-runner uses (default: uvm-runner)
#   CONFIG_WAIT     seconds the boot hook waits for a config (default: 90)
set -euo pipefail

if [ "$(id -u)" != 0 ]; then
	exec sudo -E /bin/bash "$0" "$@"
fi

RUNNER_USER="${RUNNER_USER:-admin}"
RUNNER_VERSION="${RUNNER_VERSION:-latest}"
RUNNER_DIR="${RUNNER_DIR:-/Users/$RUNNER_USER/actions-runner}"
SHARE_TAG="${SHARE_TAG:-uvm-runner}"
CONFIG_WAIT="${CONFIG_WAIT:-90}"
LABEL=dev.0rg4n1z4t10n.uvm-runner-bootstrap

say() { echo "install-runner: $*"; }
die() { echo "install-runner: error: $*" >&2; exit 1; }

id "$RUNNER_USER" >/dev/null 2>&1 || die "user $RUNNER_USER does not exist in this image"
case "$(uname -m)" in
	arm64) PLATFORM=osx-arm64 ;;
	x86_64) PLATFORM=osx-x64 ;;
	*) die "unsupported architecture $(uname -m)" ;;
esac

api=https://api.github.com/repos/actions/runner/releases
if [ "$RUNNER_VERSION" = latest ]; then
	release_url="$api/latest"
else
	release_url="$api/tags/v${RUNNER_VERSION#v}"
fi
release_json="$(curl -fsSL --retry 5 -H 'Accept: application/vnd.github+json' ${GITHUB_TOKEN:+-H "Authorization: Bearer $GITHUB_TOKEN"} "$release_url")" ||
	die "cannot read $release_url"
# Works whether the JSON is pretty-printed or not, and with < > escaped as \u003c \u003e.
release_json="$(printf '%s' "$release_json" | sed 's/\\u003c/</g; s/\\u003e/>/g')"
version="$(printf '%s' "$release_json" | grep -o '"tag_name": *"[^"]*"' | head -n1 | sed 's/.*"v\{0,1\}\([^"]*\)"$/\1/')"
[ -n "$version" ] || die "cannot find the runner version in the release data"

sha="${RUNNER_SHA256:-}"
if [ -z "$sha" ]; then
	# Release notes carry <!-- BEGIN SHA osx-arm64 -->HASH<!-- END SHA osx-arm64 -->.
	sha="$(printf '%s' "$release_json" | grep -o "BEGIN SHA $PLATFORM -->[0-9a-f]\{64\}" | head -n1 | sed 's/.*-->//')" || true
fi
[ -n "$sha" ] || die "cannot find the archive checksum for runner $version; set RUNNER_SHA256"

archive="actions-runner-$PLATFORM-$version.tar.gz"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
say "downloading actions runner $version ($PLATFORM)"
curl -fsSL --retry 5 -o "$tmp/$archive" "https://github.com/actions/runner/releases/download/v$version/$archive"
echo "$sha  $tmp/$archive" | shasum -a 256 -c - >/dev/null || die "checksum mismatch for $archive"

rm -rf "$RUNNER_DIR"
mkdir -p "$RUNNER_DIR"
tar -xzf "$tmp/$archive" -C "$RUNNER_DIR"
chown -R "$RUNNER_USER" "$RUNNER_DIR"
say "installed the runner in $RUNNER_DIR"

cat >/etc/uvm-runner.conf <<EOF
# Written by install-runner.sh. Read by the uvm-runner boot hook.
RUNNER_USER='$RUNNER_USER'
RUNNER_DIR='$RUNNER_DIR'
SHARE_TAG='$SHARE_TAG'
CONFIG_WAIT='$CONFIG_WAIT'
EOF
chmod 644 /etc/uvm-runner.conf

mkdir -p /usr/local/libexec
cat >/usr/local/libexec/uvm-runner-bootstrap <<'EOF'
#!/bin/bash
# uvm-runner boot hook: run one GitHub Actions job if the host shared a
# runner config, then power off. Does nothing for interactive VMs.
set -u
exec >>/var/log/uvm-runner-bootstrap.log 2>&1
log() { echo "$(date '+%Y-%m-%dT%H:%M:%S') $*"; }

RUNNER_USER=admin RUNNER_DIR=/Users/admin/actions-runner SHARE_TAG=uvm-runner CONFIG_WAIT=90
[ -r /etc/uvm-runner.conf ] && . /etc/uvm-runner.conf

mnt=/private/var/run/uvm-runner-share
cfg=""
deadline=$(( $(date +%s) + CONFIG_WAIT ))
while [ "$(date +%s)" -lt "$deadline" ]; do
	for d in "/Volumes/My Shared Files/$SHARE_TAG" "$mnt/$SHARE_TAG"; do
		if [ -s "$d/jitconfig" ]; then cfg="$d/jitconfig"; break 2; fi
	done
	# Mount the shares ourselves in case nobody has logged in to automount them.
	if ! mount | grep -q " on $mnt "; then
		mkdir -p "$mnt"
		mount_virtiofs com.apple.virtio-fs.automount "$mnt" 2>/dev/null || true
	fi
	sleep 2
done
if [ -z "$cfg" ]; then
	log "no runner config shared with this VM; leaving it alone"
	exit 0
fi
jit="$(cat "$cfg")"
case "$jit" in
	*[!A-Za-z0-9+/=]*) log "runner config is not base64; refusing to use it"; exit 1 ;;
esac
log "found a runner config; starting one job as $RUNNER_USER"

uid="$(id -u "$RUNNER_USER")"
autologin="$(defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null || true)"
if [ "$autologin" = "$RUNNER_USER" ]; then
	# Give automatic login a minute so the job runs in a GUI session, as on
	# GitHub-hosted runners (UI tests, keychain access).
	for _ in $(seq 1 30); do
		[ "$(stat -f %Su /dev/console)" = "$RUNNER_USER" ] && break
		sleep 2
	done
fi
cmd="cd '$RUNNER_DIR' && exec ./run.sh --jitconfig '$jit'"
if [ "$(stat -f %Su /dev/console)" = "$RUNNER_USER" ]; then
	launchctl asuser "$uid" su -l "$RUNNER_USER" -c "$cmd"
else
	su -l "$RUNNER_USER" -c "$cmd"
fi
rc=$?
log "runner exited with status $rc; powering off"
shutdown -h now
EOF
chmod 755 /usr/local/libexec/uvm-runner-bootstrap
chown root:wheel /usr/local/libexec/uvm-runner-bootstrap

cat >"/Library/LaunchDaemons/$LABEL.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key>
	<string>$LABEL</string>
	<key>ProgramArguments</key>
	<array>
		<string>/usr/local/libexec/uvm-runner-bootstrap</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
</dict>
</plist>
EOF
chmod 644 "/Library/LaunchDaemons/$LABEL.plist"
chown root:wheel "/Library/LaunchDaemons/$LABEL.plist"

# Runners must not sleep in the middle of a job.
pmset -a sleep 0 displaysleep 0 disksleep 0 >/dev/null 2>&1 || true

say "done; the boot hook runs on the next boot"
