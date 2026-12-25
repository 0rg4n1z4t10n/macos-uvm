#if os(macOS) && arch(arm64)
import AppKit
import UVMCore
import Virtualization

/// Turns System Integrity Protection off in a guest, which macOS only allows
/// from recoveryOS. There is no agent in recoveryOS, so this boots the VM into
/// recovery and types into it through a VZVirtualMachineView (synthetic key
/// events), then boots normally and checks `csrutil status` through the agent.
/// Each keystroke script is tried in turn until the check passes.
///
/// SIP's state lives in the VM's NVRAM (auxiliary storage), which is part of
/// the image, so a SIP-off base stays SIP-off when pulled on another Mac.
@MainActor
public enum Recovery {
    public enum Action: Equatable, Sendable {
        case wait(Double)
        case key(String)      // "return", "right", "cmd+shift+t", ...
        case type(String)     // text, typed character by character
    }

    /// Parses "wait 10", "key cmd+shift+t", "type csrutil disable".
    public static func parse(_ lines: [String]) throws -> [Action] {
        try lines.map { line in
            let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
            guard let verb = parts.first else { throw UVMError.usage("empty recovery script line") }
            let arg = parts.count > 1 ? parts[1] : ""
            switch verb {
            case "wait":
                guard let s = Double(arg) else { throw UVMError.usage("recovery script: wait needs seconds") }
                return .wait(s)
            case "key": return .key(arg)
            case "type": return .type(arg)
            default: throw UVMError.usage("recovery script: unknown action '\(verb)' (wait, key, type)")
            }
        }
    }

    /// Keystroke scripts tried in order. They differ in the order csrutil asks
    /// for confirmation and credentials across macOS versions; input meant for a
    /// prompt that doesn't appear lands in the shell and does no harm.
    public static func defaultScripts(user: String, password: String) -> [[Action]] {
        let reach: [Action] = [
            .wait(45),                 // recoveryOS boot
            .key("return"), .wait(8),   // language chooser, if shown
            .key("return"), .wait(5),   // user picker: the only admin is preselected
            .type(password), .key("return"), .wait(15),
            .key("cmd+shift+t"), .wait(10), // Utilities > Terminal
        ]
        let finish: [Action] = [.wait(8), .type("halt"), .key("return"), .wait(20)]
        let yesFirst: [Action] = [
            .type("csrutil disable"), .key("return"), .wait(5),
            .type("y"), .key("return"), .wait(5),
            .type(user), .key("return"), .wait(3),
            .type(password), .key("return"),
        ]
        let credentialsFirst: [Action] = [
            .type("csrutil disable"), .key("return"), .wait(5),
            .type(user), .key("return"), .wait(3),
            .type(password), .key("return"), .wait(5),
            .type("y"), .key("return"),
        ]
        let slow = reach.map { a -> Action in if case let .wait(s) = a { return .wait(s * 2) }; return a }
        return [reach + yesFirst + finish, reach + credentialsFirst + finish, slow + yesFirst + finish]
    }

    /// Runs the scripts until SIP reads as disabled. `bundle` must not be running.
    public static func disableSIP(bundle: VMBundle, scripts: [[Action]], agentTimeout: TimeInterval,
                                  log: (String) -> Void) async throws {
        if try await sipDisabled(bundle: bundle, agentTimeout: agentTimeout) {
            log("  SIP is already off")
            return
        }
        for (i, script) in scripts.enumerated() {
            log("  turning SIP off in recoveryOS (attempt \(i + 1) of \(scripts.count))")
            try await runInRecovery(bundle: bundle, script: script)
            if try await sipDisabled(bundle: bundle, agentTimeout: agentTimeout) {
                log("  SIP is off")
                return
            }
        }
        throw UVMError("could not turn SIP off in recoveryOS after \(scripts.count) attempts; set a working `recovery:` script in the manifest",
                       tag: "build-failed")
    }

    static func controlPath(_ bundle: VMBundle) throws -> String {
        try ControlSocket.path(for: bundle.url.deletingLastPathComponent(), name: "recovery-\(UUID().uuidString.prefix(8))")
    }

    /// Boots normally and asks the agent for `csrutil status`.
    static func sipDisabled(bundle: VMBundle, agentTimeout: TimeInterval) async throws -> Bool {
        let runner = try VMRunner(bundle: bundle, config: try bundle.config(), options: RunOptions(), controlPath: controlPath(bundle))
        try await runner.start()
        defer { Task { @MainActor in await runner.stop(timeout: 120) } }
        _ = try await runner.waitForAgent(timeout: agentTimeout)
        let channel = try await runner.connectAgent()
        let out = OutputBuffer()
        let request = AgentProtocol.Request(op: .exec, argv: ["/usr/bin/csrutil", "status"], user: "root")
        _ = try await Task.detached {
            try AgentClient.exec(channel, request, io: .init(stdin: nil, stdout: out.append, stderr: { _ in }), stdinData: Data())
        }.value
        await runner.stop(timeout: 120)
        return out.text.lowercased().contains("status: disabled")
    }

    static func runInRecovery(bundle: VMBundle, script: [Action]) async throws {
        let runner = try VMRunner(bundle: bundle, config: try bundle.config(), options: RunOptions(), controlPath: controlPath(bundle))
        try await runner.start(recovery: true)
        let keyboard = Keyboard(vm: runner.vm)
        for action in script {
            if runner.stopped { break }
            switch action {
            case let .wait(s): try? await Task.sleep(nanoseconds: UInt64(s * 1e9))
            case let .key(k): try await keyboard.press(k)
            case let .type(t): await keyboard.type(t)
            }
        }
        // `halt` stops the VM; if it didn't, force it off.
        let deadline = Date().addingTimeInterval(30)
        while !runner.stopped, Date() < deadline { try? await Task.sleep(nanoseconds: 500_000_000) }
        await runner.stop(timeout: 0, force: true)
        keyboard.close()
    }
}

final class OutputBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func append(_ d: Data) { lock.lock(); data.append(d); lock.unlock() }
    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: data, as: UTF8.self) }
}

/// Sends key events to a VM through an off-screen VZVirtualMachineView.
@MainActor
final class Keyboard {
    private let window: NSWindow
    private let view: VZVirtualMachineView

    init(vm: VZVirtualMachine) {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        view = VZVirtualMachineView()
        view.virtualMachine = vm
        view.capturesSystemKeys = true
        window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 1024, height: 768),
                          styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        window.orderFrontRegardless()
        window.makeFirstResponder(view)
    }

    func close() { window.orderOut(nil) }

    static let modifierKeys: [String: (UInt16, NSEvent.ModifierFlags)] = [
        "cmd": (55, .command), "shift": (56, .shift), "alt": (58, .option), "option": (58, .option), "ctrl": (59, .control),
    ]

    static let namedKeys: [String: UInt16] = [
        "return": 36, "enter": 36, "tab": 48, "space": 49, "delete": 51, "escape": 53, "esc": 53,
        "left": 123, "right": 124, "down": 125, "up": 126, "f2": 120,
    ]

    /// US layout: character -> (key code, needs shift).
    static let characters: [Character: (UInt16, Bool)] = {
        var map: [Character: (UInt16, Bool)] = [:]
        let letters: [(Character, UInt16)] = [("a", 0), ("s", 1), ("d", 2), ("f", 3), ("h", 4), ("g", 5), ("z", 6), ("x", 7),
            ("c", 8), ("v", 9), ("b", 11), ("q", 12), ("w", 13), ("e", 14), ("r", 15), ("y", 16), ("t", 17), ("o", 31),
            ("u", 32), ("i", 34), ("p", 35), ("l", 37), ("j", 38), ("k", 40), ("n", 45), ("m", 46)]
        for (c, code) in letters {
            map[c] = (code, false)
            map[Character(c.uppercased())] = (code, true)
        }
        let plain: [(Character, UInt16)] = [("1", 18), ("2", 19), ("3", 20), ("4", 21), ("6", 22), ("5", 23), ("=", 24),
            ("9", 25), ("7", 26), ("-", 27), ("8", 28), ("0", 29), ("]", 30), ("[", 33), ("'", 39), (";", 41),
            ("\\", 42), (",", 43), ("/", 44), (".", 47), ("`", 50), (" ", 49)]
        for (c, code) in plain { map[c] = (code, false) }
        let shifted: [(Character, UInt16)] = [("!", 18), ("@", 19), ("#", 20), ("$", 21), ("^", 22), ("%", 23), ("+", 24),
            ("(", 25), ("&", 26), ("_", 27), ("*", 28), (")", 29), ("}", 30), ("{", 33), ("\"", 39), (":", 41),
            ("|", 42), ("<", 43), ("?", 44), (">", 47), ("~", 50)]
        for (c, code) in shifted { map[c] = (code, true) }
        return map
    }()

    private func send(_ type: NSEvent.EventType, code: UInt16, flags: NSEvent.ModifierFlags, chars: String = "") {
        guard let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                           context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                           isARepeat: false, keyCode: code) else { return }
        switch type {
        case .keyDown: view.keyDown(with: event)
        case .keyUp: view.keyUp(with: event)
        default: view.flagsChanged(with: event)
        }
    }

    private func stroke(code: UInt16, modifiers: [String], chars: String) async {
        var flags: NSEvent.ModifierFlags = []
        for m in modifiers {
            guard let (mcode, mflag) = Self.modifierKeys[m] else { continue }
            flags.insert(mflag)
            send(.flagsChanged, code: mcode, flags: flags)
        }
        send(.keyDown, code: code, flags: flags, chars: chars)
        try? await Task.sleep(nanoseconds: 40_000_000)
        send(.keyUp, code: code, flags: flags, chars: chars)
        for m in modifiers.reversed() {
            guard let (mcode, mflag) = Self.modifierKeys[m] else { continue }
            flags.remove(mflag)
            send(.flagsChanged, code: mcode, flags: flags)
        }
        try? await Task.sleep(nanoseconds: 60_000_000)
    }

    /// Presses a key combination such as "return" or "cmd+shift+t".
    func press(_ combo: String) async throws {
        var parts = combo.lowercased().split(separator: "+").map(String.init)
        guard let last = parts.popLast() else { throw UVMError.usage("empty key") }
        if let code = Self.namedKeys[last] {
            await stroke(code: code, modifiers: parts, chars: last == "return" || last == "enter" ? "\r" : "")
        } else if last.count == 1, let (code, shift) = Self.characters[Character(last)] {
            await stroke(code: code, modifiers: parts + (shift ? ["shift"] : []), chars: last)
        } else {
            throw UVMError.usage("unknown key '\(combo)'")
        }
    }

    func type(_ text: String) async {
        for c in text {
            guard let (code, shift) = Self.characters[c] else { continue }
            await stroke(code: code, modifiers: shift ? ["shift"] : [], chars: String(c))
        }
    }
}
#endif
