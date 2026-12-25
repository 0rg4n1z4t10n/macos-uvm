import AppKit
import SwiftUI

final class Runner: ObservableObject {
    @Published var text = ""
    @Published var running = false
    private var process: Process?
    private var last = ""

    private var tool: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/uvm-boot-test") }

    func start(_ arguments: [String]) {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = tool
        p.arguments = arguments
        p.standardOutput = pipe
        p.standardError = pipe
        text = ""
        last = arguments.first ?? ""
        running = true
        let copy = ["check", "report", "open"].contains(arguments.first) ? copyFile(arguments.last! + ".txt") : nil
        pipe.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            try? copy?.write(contentsOf: d)
            let s = String(decoding: d, as: UTF8.self)
            DispatchQueue.main.async { self.text += s }
        }
        p.terminationHandler = { _ in DispatchQueue.main.async { self.running = false; self.process = nil } }
        do { try p.run(); process = p } catch { text = error.localizedDescription; running = false }
    }

    private func copyFile(_ name: String) -> FileHandle? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = caches.appendingPathComponent("macos-uvm-boot-test")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        return try? FileHandle(forWritingTo: file)
    }

    func stop() { process?.terminate() }

    func saveWhole() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let whole = caches.appendingPathComponent("macos-uvm-boot-test/check-whole.txt")
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "macos-boot-test-report.txt"
        guard panel.runModal() == .OK, let to = panel.url else { return }
        let more = last == "check" ? (try? String(contentsOf: whole, encoding: .utf8)) ?? "" : ""
        try? (text + more).write(to: to, atomically: true, encoding: .utf8)
    }
}

struct ContentView: View {
    @StateObject private var runner = Runner()

    private let facts = [
        ("Downloads", "@DOWNLOAD@ from Apple's download server, once, and the keys for two parts from Apple's key server. Safari and Calculator download 2.5 GB more, once. Nothing is uploaded."),
        ("Disk", "@DISK@ in ~/Library/Caches/macos-uvm-boot-test, and @SAFARI@ more with Safari or Calculator, which need 20 GB free while their disks are made. Remove Files deletes it."),
        ("Permissions", "None. No administrator password and no change to system settings. The virtual machine sees no files of this Mac but a copy of its Calculator. It opens captive.apple.com and www.apple.com, and the pages you visit in a browser there, through this Mac's connection."),
        ("Load", "Up to 8 GB of memory and four processor cores, for 12 minutes at most after the download, about 5 for Test Drawing. An app opened in the VM ends when you quit it, when you press Stop, or by itself after 20 minutes."),
        ("Report", "Chip, macOS version, timings and the test kernel's log. No names, serial numbers or files."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Starts macOS in a small virtual machine. Test Drawing tries several settings of its graphics card and says which of them draw. Time Starts times each stage up to the first command answered inside it. Open in the VM shows an app of the virtual machine in windows of this Mac: Terminal, Calculator, Disk Utility, recovery's Web Browser or Safari. If no window opens within a minute, it says so and stops.")
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(facts, id: \.0) { f in
                    GridRow { Text(f.0).bold(); Text(f.1) }
                }
            }
            HStack {
                Button("Test Drawing") { runner.start(["check"]) }
                    .keyboardShortcut(.defaultAction).disabled(runner.running)
                Button("Time Starts") { runner.start(["report"]) }.disabled(runner.running)
                Menu("Open in the VM") {
                    Button("Terminal") { runner.start(["open", "terminal"]) }
                    Button("Calculator (with Safari's files)") { runner.start(["open", "calculator"]) }
                    Button("Disk Utility") { runner.start(["open", "disk-utility"]) }
                    Button("Web Browser") { runner.start(["open", "web-browser"]) }
                    Button("Safari (2.5 GB more)") { runner.start(["open", "safari"]) }
                }.fixedSize().disabled(runner.running)
                Button("Stop") { runner.stop() }.disabled(!runner.running)
                if runner.running { ProgressView().controlSize(.small) }
                Spacer()
                Button("Copy Report") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(runner.text, forType: .string)
                }.disabled(runner.text.isEmpty)
                Button("Save Whole Report…") { runner.saveWhole() }.disabled(runner.text.isEmpty || runner.running)
                Button("Remove Files") { runner.start(["clean"]) }.disabled(runner.running)
            }
            ScrollView {
                Text(runner.text).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .background(Color(nsColor: .textBackgroundColor)).border(Color(nsColor: .separatorColor))
        }
        .padding(16).frame(minWidth: 760, minHeight: 560)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in runner.stop() }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct BootTestApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    var body: some Scene { Window("macOS Boot Test", id: "main") { ContentView() } }
}
