import AppKit
import SwiftUI

final class Runner: ObservableObject {
    @Published var text = ""
    @Published var running = false
    private var process: Process?

    private var tool: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/uvm-boot-test") }

    func start(_ arguments: [String]) {
        let p = Process()
        let pipe = Pipe()
        p.executableURL = tool
        p.arguments = arguments
        p.standardOutput = pipe
        p.standardError = pipe
        text = ""
        running = true
        let copy = arguments == ["report"] ? reportFile() : nil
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

    private func reportFile() -> FileHandle? {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = caches.appendingPathComponent("macos-uvm-boot-test")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent("report.txt")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        return try? FileHandle(forWritingTo: file)
    }

    func stop() { process?.terminate() }
}

struct ContentView: View {
    @StateObject private var runner = Runner()

    private let facts = [
        ("Downloads", "@DOWNLOAD@ from Apple's download server, once. Nothing is uploaded."),
        ("Disk", "@DISK@ in ~/Library/Caches/macos-uvm-boot-test. Remove Files deletes it."),
        ("Permissions", "None. No administrator password and no change to system settings. The virtual machine has no network and sees no files of this Mac."),
        ("Load", "Up to 8 GB of memory and four processor cores, for 12 minutes at most after the download."),
        ("Report", "Chip, macOS version, timings and the test kernel's log. No names, serial numbers or files."),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Starts Apple's virtual machine kernel directly and times each stage up to the first command answered inside it.")
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(facts, id: \.0) { f in
                    GridRow { Text(f.0).bold(); Text(f.1) }
                }
            }
            HStack {
                Button("Download and Run") { runner.start(["report"]) }
                    .keyboardShortcut(.defaultAction).disabled(runner.running)
                Button("Stop") { runner.stop() }.disabled(!runner.running)
                if runner.running { ProgressView().controlSize(.small) }
                Spacer()
                Button("Copy Report") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(runner.text, forType: .string)
                }.disabled(runner.text.isEmpty)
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
