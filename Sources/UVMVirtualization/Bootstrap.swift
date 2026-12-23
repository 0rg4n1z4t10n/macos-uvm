#if os(macOS) && arch(arm64)
import Foundation
import UVMCore

/// Prepares a freshly installed (never booted) macOS disk without clicking
/// through Setup Assistant: it mounts the guest's Data volume on the host and
/// creates the user, marks setup done, enables SSH and installs uvm-agent.
/// Writing root-owned files into the guest needs root, so this runs a script with sudo.
public enum Bootstrap {
    public struct Options {
        public var createUser: Bool
        public var user: BuildManifest.User
        public var agentBinary: URL

        public init(createUser: Bool, user: BuildManifest.User, agentBinary: URL) {
            self.createUser = createUser
            self.user = user
            self.agentBinary = agentBinary
        }
    }

    public static let agentLabel = "dev.uvm.agent"

    public static var agentPlist: String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
          <key>Label</key><string>\(agentLabel)</string>
          <key>ProgramArguments</key>
          <array><string>/usr/local/bin/uvm-agent</string></array>
          <key>RunAtLoad</key><true/>
          <key>KeepAlive</key><true/>
          <key>StandardErrorPath</key><string>/var/log/uvm-agent.log</string>
          <key>StandardOutPath</key><string>/var/log/uvm-agent.log</string>
        </dict>
        </plist>
        """
    }

    /// macOS stores the auto-login password XOR'd with a fixed key, padded to 12 bytes.
    public static func kcpassword(_ password: String) -> Data {
        let key: [UInt8] = [0x7D, 0x89, 0x52, 0x23, 0xD2, 0xBC, 0xDD, 0xEA, 0xA3, 0xB9, 0x1F]
        var bytes = Array(password.utf8)
        bytes.append(0)
        while bytes.count % 12 != 0 { bytes.append(0) }
        return Data(bytes.enumerated().map { $0.element ^ key[$0.offset % key.count] })
    }

    /// Finds uvm-agent: $UVM_AGENT_PATH, next to the uvm binary, or in ../libexec/macos-uvm.
    public static func locateAgent() throws -> URL {
        if let env = ProcessInfo.processInfo.environment["UVM_AGENT_PATH"], !env.isEmpty {
            return URL(fileURLWithPath: env)
        }
        let exe = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
        let dir = exe.deletingLastPathComponent()
        let candidates = [
            dir.appendingPathComponent("uvm-agent"),
            dir.deletingLastPathComponent().appendingPathComponent("libexec/macos-uvm/uvm-agent"),
            URL(fileURLWithPath: "/usr/local/libexec/macos-uvm/uvm-agent"),
        ]
        guard let found = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0.path) }) else {
            throw UVMError.notFound("uvm-agent binary (set UVM_AGENT_PATH)")
        }
        return found
    }

    public static func run(disk: URL, options: Options) throws {
        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-bootstrap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }
        let plist = workDir.appendingPathComponent("agent.plist")
        try agentPlist.write(to: plist, atomically: true, encoding: .utf8)
        let kc = workDir.appendingPathComponent("kcpassword")
        try kcpassword(options.user.password).write(to: kc)
        let header = """
        #!/bin/bash
        set -euo pipefail
        DISK="$1"; AGENT="$2"; PLIST="$3"; CREATE_USER="$4"; GUEST_USER="$5"; AUTOLOGIN="$6"; KCPASSWORD="$7"
        PASSWORD="${UVM_BOOTSTRAP_PASSWORD:-admin}"

        """
        let script = workDir.appendingPathComponent("bootstrap.sh")
        try (header + mountPrelude + "\n" + bootstrapBody).write(to: script, atomically: true, encoding: .utf8)
        try runPrivileged(["/bin/bash", script.path, disk.path, options.agentBinary.path, plist.path,
                           options.createUser ? "1" : "0", options.user.name, options.user.autologin ? "1" : "0", kc.path],
                          env: ["UVM_BOOTSTRAP_PASSWORD": options.user.password], what: "preparing the guest disk")
    }

    /// Runs a host-side step against the guest's Data volume: the volume is
    /// mounted (with ownership) and its path is in $UVM_DATA. Needs sudo.
    public static func runOffline(disk: URL, script: URL?, command: String?, env: [String: String]) throws {
        let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("uvm-offline-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workDir) }
        let step = workDir.appendingPathComponent("step.sh")
        if let script {
            try FileManager.default.copyItem(at: script, to: step)
        } else {
            try ("#!/bin/bash\nset -euo pipefail\n" + (command ?? "")).write(to: step, atomically: true, encoding: .utf8)
        }
        let wrapper = workDir.appendingPathComponent("offline.sh")
        let text = """
        #!/bin/bash
        set -euo pipefail
        DISK="$1"; STEP="$2"

        """ + mountPrelude + """

        export UVM_DATA="$DATA"
        /bin/bash "$STEP"
        sync
        """
        try text.write(to: wrapper, atomically: true, encoding: .utf8)
        try runPrivileged(["/bin/bash", wrapper.path, disk.path, step.path], env: env, what: "offline step")
    }

    static func runPrivileged(_ command: [String], env extra: [String: String], what: String) throws {
        var args = command
        var env = ProcessInfo.processInfo.environment
        for (k, v) in extra { env[k] = v }
        if getuid() != 0 {
            // Pass values through the environment, not the argument list (visible in ps).
            args = ["/usr/bin/sudo", "--preserve-env=\(extra.keys.sorted().joined(separator: ","))"] + args
            if extra.isEmpty { args.remove(at: 1) }
            FileHandle.standardError.write(Data("uvm: \(what) needs administrator rights (sudo)\n".utf8))
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: args[0])
        p.arguments = Array(args.dropFirst())
        p.environment = env
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw UVMError("\(what) failed (exit \(p.terminationStatus))", tag: "build-failed")
        }
    }

    /// Attaches the raw disk in $DISK and sets $DATA to the mounted guest Data volume.
    static let mountPrelude = #"""
    log() { echo "uvm-offline: $*" >&2; }

    ATTACH_OUT=$(hdiutil attach -imagekey diskimage-class=CRawDiskImage -nomount -noverify -noautofsck "$DISK")
    WHOLE=$(echo "$ATTACH_OUT" | awk 'NR==1 {print $1}')
    WHOLE=${WHOLE#/dev/}
    MNTROOT=$(mktemp -d /tmp/uvm-mnt.XXXXXX)
    MOUNTED=()
    cleanup() {
      for m in "${MOUNTED[@]:-}"; do [ -n "$m" ] && diskutil unmount force "$m" >/dev/null 2>&1 || true; done
      hdiutil detach -force "/dev/$WHOLE" >/dev/null 2>&1 || true
      rm -rf "$MNTROOT" 2>/dev/null || true
    }
    trap cleanup EXIT
    log "attached $DISK as /dev/$WHOLE"
    sleep 2

    # The APFS container shows up as a separate synthesized disk whose physical store is one of our partitions.
    DATA=""
    for id in $(diskutil list | grep -oE 'disk[0-9]+s[0-9]+$' | sort -u); do
      store=$(diskutil info "$id" 2>/dev/null | awk -F': *' '/APFS Physical Store/ {print $2}' | tr -d ' ')
      case "$store" in "${WHOLE}"s*) ;; *) continue ;; esac
      mp=$(diskutil info "$id" | awk -F': *' '/Mount Point/ {print $2}')
      if [ -z "$mp" ]; then
        target="$MNTROOT/$id"
        mkdir -p "$target"
        if diskutil mount -mountPoint "$target" "$id" >/dev/null 2>&1; then
          mp="$target"
          MOUNTED+=("$target")
        else
          continue
        fi
      fi
      if [ -d "$mp/private/var/db/dslocal/nodes/Default" ]; then
        DATA="$mp"
        diskutil enableOwnership "$id" >/dev/null 2>&1 || true
        break
      fi
    done
    [ -n "$DATA" ] || { log "could not find the guest's Data volume"; exit 1; }
    log "guest Data volume at $DATA"
    """#

    static let bootstrapBody = #"""

    if [ "$CREATE_USER" = "1" ]; then
      NODE="$DATA/private/var/db/dslocal/nodes/Default"
      U="/Local/Target/Users/$GUEST_USER"
      if ! dscl -f "$NODE" localonly -read "$U" >/dev/null 2>&1; then
        log "creating user $GUEST_USER"
        dscl -f "$NODE" localonly -create "$U"
        dscl -f "$NODE" localonly -create "$U" UserShell /bin/zsh
        dscl -f "$NODE" localonly -create "$U" RealName "$GUEST_USER"
        dscl -f "$NODE" localonly -create "$U" UniqueID 501
        dscl -f "$NODE" localonly -create "$U" PrimaryGroupID 20
        dscl -f "$NODE" localonly -create "$U" NFSHomeDirectory "/Users/$GUEST_USER"
        dscl -f "$NODE" localonly -create "$U" GeneratedUID "$(uuidgen)"
        dscl -f "$NODE" localonly -passwd "$U" "$PASSWORD"
        dscl -f "$NODE" localonly -append /Local/Target/Groups/admin GroupMembership "$GUEST_USER"
      fi
      HOME_DIR="$DATA/Users/$GUEST_USER"
      mkdir -p "$HOME_DIR/Library/Preferences"
      for key in DidSeeCloudSetup DidSeeSiriSetup DidSeePrivacy DidSeeScreenTime DidSeeAppearanceSetup \
                 DidSeeTouchIDSetup DidSeeAccessibility DidSeeActivationLock DidSeeApplePaySetup \
                 DidSeeSyncSetup DidSeeSyncSetup2 DidSeeTrueTonePrivacy DidSeeiCloudLoginForStorageServices \
                 DidSeeIntelligence DidSeeLockdownMode DidSeeTermsOfAddress DidSeeAvatarSetup; do
        defaults write "$HOME_DIR/Library/Preferences/com.apple.SetupAssistant" "$key" -bool true
      done
      defaults write "$HOME_DIR/Library/Preferences/com.apple.SetupAssistant" LastSeenCloudProductVersion -string 99.0
      chown -R 501:20 "$HOME_DIR"
      chmod 750 "$HOME_DIR"

      touch "$DATA/private/var/db/.AppleSetupDone"
      mkdir -p "$DATA/private/etc/sudoers.d"
      echo "$GUEST_USER ALL=(ALL) NOPASSWD: ALL" > "$DATA/private/etc/sudoers.d/uvm-$GUEST_USER"
      chown 0:0 "$DATA/private/etc/sudoers.d/uvm-$GUEST_USER"
      chmod 440 "$DATA/private/etc/sudoers.d/uvm-$GUEST_USER"

      mkdir -p "$DATA/private/var/db/com.apple.xpc.launchd"
      defaults write "$DATA/private/var/db/com.apple.xpc.launchd/disabled.plist" com.openssh.sshd -bool false

      if [ "$AUTOLOGIN" = "1" ]; then
        defaults write "$DATA/Library/Preferences/com.apple.loginwindow" autoLoginUser -string "$GUEST_USER"
        cp "$KCPASSWORD" "$DATA/private/etc/kcpassword"
        chown 0:0 "$DATA/private/etc/kcpassword"
        chmod 600 "$DATA/private/etc/kcpassword"
      fi
    fi

    log "installing uvm-agent"
    mkdir -p "$DATA/usr/local/bin" "$DATA/Library/LaunchDaemons"
    cp "$AGENT" "$DATA/usr/local/bin/uvm-agent"
    chown 0:0 "$DATA/usr/local/bin/uvm-agent"
    chmod 755 "$DATA/usr/local/bin/uvm-agent"
    xattr -c "$DATA/usr/local/bin/uvm-agent" 2>/dev/null || true
    cp "$PLIST" "$DATA/Library/LaunchDaemons/dev.uvm.agent.plist"
    chown 0:0 "$DATA/Library/LaunchDaemons/dev.uvm.agent.plist"
    chmod 644 "$DATA/Library/LaunchDaemons/dev.uvm.agent.plist"
    sync
    log "done"
    """#
}
#endif
