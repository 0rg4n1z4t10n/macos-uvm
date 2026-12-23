#!/bin/bash
# install-runner.sh: turns a macOS image into an ephemeral GitHub Actions runner.
#
# Run it as a provisioning step of an image manifest, for example:
#
#   provision:
#     - script: ../runner/guest/install-runner.sh
#       env: { RUNNER_USER: admin }
#
# It installs the GitHub Actions runner and a hook that watches for a one-time
# runner config shared from the host (/Volumes/My Shared Files/uvm-runner/
# jitconfig). When one appears, after a cold boot or a restore from saved
# state, it runs exactly one job and powers the VM off. If none appears, as
# when you start the image yourself with `uvm run`, it does nothing.
#
# Settings (environment variables):
#   RUNNER_USER     account that runs jobs (default: admin)
#   RUNNER_VERSION  actions/runner version like 2.330.0, or "latest" (default)
#   RUNNER_SHA256   expected SHA-256 of the runner archive (default: taken from
#                   the release notes; the install stops if it can't be checked)
#   RUNNER_DIR      install directory (default: /Users/$RUNNER_USER/actions-runner)
#   SHARE_TAG       virtio-fs tag uvm-runner uses (default: uvm-runner)
set -euo pipefail

if [ "$(id -u)" != 0 ]; then
	exec sudo -E /bin/bash "$0" "$@"
fi

RUNNER_USER="${RUNNER_USER:-admin}"
RUNNER_VERSION="${RUNNER_VERSION:-latest}"
RUNNER_DIR="${RUNNER_DIR:-/Users/$RUNNER_USER/actions-runner}"
SHARE_TAG="${SHARE_TAG:-uvm-runner}"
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
EOF
chmod 644 /etc/uvm-runner.conf

mkdir -p /usr/local/libexec
cat >/usr/local/libexec/uvm-runner-bootstrap <<'EOF'
#!/bin/bash
# uvm-runner hook: waits for the host to share a one-time runner config, runs
# that one GitHub Actions job, then powers the VM off. It keeps watching
# rather than checking once at boot, because a VM may be restored from a
# saved state and get its config seconds later. VMs that never get a config
# (interactive use) are left alone.
set -u
exec >>/var/log/uvm-runner-bootstrap.log 2>&1
log() { echo "$(date '+%Y-%m-%dT%H:%M:%S') $*"; }

RUNNER_USER=admin RUNNER_DIR=/Users/admin/actions-runner SHARE_TAG=uvm-runner
[ -r /etc/uvm-runner.conf ] && . /etc/uvm-runner.conf

mnt=/private/var/run/uvm-runner-share
done_marker=/private/var/run/uvm-runner.done
if [ -e "$done_marker" ]; then
	log "this VM already ran its job; not starting another"
	exit 0
fi

cfg=""
n=0
while [ -z "$cfg" ]; do
	for f in "/Volumes/My Shared Files/$SHARE_TAG/jitconfig" "$mnt/$SHARE_TAG/jitconfig" /private/var/run/uvm-runner/jitconfig; do
		if [ -s "$f" ]; then cfg="$f"; break; fi
	done
	[ -n "$cfg" ] && break
	# Every few seconds, mount the shares ourselves in case nobody logged in
	# to automount them or the share appeared after a restore.
	if [ $((n % 5)) -eq 0 ] && ! mount | grep -q " on $mnt "; then
		mkdir -p "$mnt"
		mount_virtiofs com.apple.virtio-fs.automount "$mnt" 2>/dev/null || true
	fi
	n=$((n + 1))
	sleep 1
done
jit="$(cat "$cfg")"
case "$jit" in
	*[!A-Za-z0-9+/=]*) log "runner config is not base64; refusing to use it"; exit 1 ;;
esac
touch "$done_marker"
log "found a runner config; starting one job as $RUNNER_USER"

# A restored VM's clock is as old as its saved state; GitHub needs it right.
sntp -t 5 -sS time.apple.com >/dev/null 2>&1 || log "could not sync the clock"

autologin="$(defaults read /Library/Preferences/com.apple.loginwindow autoLoginUser 2>/dev/null || true)"
if [ "$autologin" = "$RUNNER_USER" ]; then
	# Give automatic login up to a minute so the job runs in a GUI session,
	# as on GitHub-hosted runners (UI tests, keychain access).
	for _ in $(seq 1 60); do
		[ "$(stat -f %Su /dev/console)" = "$RUNNER_USER" ] && break
		sleep 1
	done
fi
# Start the runner as a launchd job, as actions/runner's own service does:
# in the user's GUI session when there is one, otherwise in a fresh security
# session (SessionCreate) so keychain-based signing works without auto-login.
job=dev.0rg4n1z4t10n.uvm-runner-job
plist=/private/var/run/$job.plist
uid="$(id -u "$RUNNER_USER")"
home="$(dscl . -read "/Users/$RUNNER_USER" NFSHomeDirectory 2>/dev/null | awk '{print $2}')"
[ -n "$home" ] || home="/Users/$RUNNER_USER"
if [ "$(stat -f %Su /dev/console)" = "$RUNNER_USER" ]; then
	domain="gui/$uid"
	who=""
else
	domain=system
	who="<key>UserName</key><string>$RUNNER_USER</string><key>GroupName</key><string>staff</string><key>SessionCreate</key><true/>"
fi
umask 077
cat >"$plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Label</key><string>$job</string>
	$who
	<key>ProgramArguments</key>
	<array>
		<string>/bin/bash</string><string>-lc</string>
		<string>cd '$RUNNER_DIR' &amp;&amp; exec ./run.sh --jitconfig '$jit'</string>
	</array>
	<key>WorkingDirectory</key><string>$RUNNER_DIR</string>
	<key>EnvironmentVariables</key>
	<dict><key>HOME</key><string>$home</string><key>USER</key><string>$RUNNER_USER</string></dict>
	<key>ProcessType</key><string>Interactive</string>
	<key>RunAtLoad</key><true/>
	<key>StandardOutPath</key><string>/var/log/uvm-runner-job.log</string>
	<key>StandardErrorPath</key><string>/var/log/uvm-runner-job.log</string>
</dict>
</plist>
PLIST
[ "$domain" = system ] || chown "$RUNNER_USER" "$plist"
if ! launchctl bootstrap "$domain" "$plist"; then
	rm -f "$plist"
	log "could not start the runner job in $domain; powering off"
	shutdown -h now
	exit 1
fi
rm -f "$plist" # launchd has read it; the config must not stay on disk
log "runner job started in $domain"
sleep 2
out=""
while out="$(launchctl print "$domain/$job" 2>/dev/null)"; do
	state="$(printf '%s\n' "$out" | sed -n 's/^[[:space:]]*state = //p' | head -n1)"
	[ "$state" = "not running" ] && break
	sleep 2
done
rc="$(printf '%s\n' "$out" | sed -n 's/^[[:space:]]*last exit code = //p' | head -n1)"
launchctl bootout "$domain/$job" 2>/dev/null || true
log "runner exited (${rc:-unknown}); powering off"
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
	<key>KeepAlive</key>
	<dict>
		<key>SuccessfulExit</key>
		<false/>
	</dict>
</dict>
</plist>
EOF
chmod 644 "/Library/LaunchDaemons/$LABEL.plist"
chown root:wheel "/Library/LaunchDaemons/$LABEL.plist"

# Runners must not sleep in the middle of a job.
pmset -a sleep 0 displaysleep 0 disksleep 0 >/dev/null 2>&1 || true

# Start watching now too, so an image saved from this running VM already has
# the hook running when it is restored.
launchctl bootstrap system "/Library/LaunchDaemons/$LABEL.plist" 2>/dev/null ||
	launchctl kickstart -k "system/$LABEL" 2>/dev/null || true

say "done; the runner hook is watching for a runner config"
