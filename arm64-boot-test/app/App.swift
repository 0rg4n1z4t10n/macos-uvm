import AppKit
import SwiftUI

/* What the window shows and starts, from Resources/window.json, so that a change of it needs no new build of this program. */
struct Contents: Decodable {
    struct Fact: Decodable { let name, text: String }
    struct Action: Decodable { let label: String; let run: [String]?; let menu: [Action]? }
    let text, report_name, folder: String
    let facts: [Fact]
    let buttons: [Action]
    let copy_output_of: [String]
    let whole: [String: String]

    static let shown: Contents = {
        let file = Bundle.main.url(forResource: "window", withExtension: "json")!
        return try! JSONDecoder().decode(Contents.self, from: Data(contentsOf: file))
    }()
}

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
        let copy = Contents.shown.copy_output_of.contains(arguments.first ?? "") ? copyFile(arguments.last! + ".txt") : nil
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
        let dir = caches.appendingPathComponent(Contents.shown.folder)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name)
        FileManager.default.createFile(atPath: file.path, contents: nil)
        return try? FileHandle(forWritingTo: file)
    }

    func stop() { process?.terminate() }

    func saveWhole() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let more = Contents.shown.whole[last].flatMap { try? String(contentsOf: caches.appendingPathComponent(Contents.shown.folder).appendingPathComponent($0), encoding: .utf8) } ?? ""
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Contents.shown.report_name
        guard panel.runModal() == .OK, let to = panel.url else { return }
        try? (text + more).write(to: to, atomically: true, encoding: .utf8)
    }
}

struct ContentView: View {
    @StateObject private var runner = Runner()
    private let shown = Contents.shown

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(shown.text)
            Grid(alignment: .topLeading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(shown.facts, id: \.name) { f in
                    GridRow { Text(f.name).bold(); Text(f.text) }
                }
            }
            HStack {
                ForEach(shown.buttons, id: \.label) { b in
                    if let menu = b.menu {
                        Menu(b.label) { ForEach(menu, id: \.label) { m in Button(m.label) { runner.start(m.run ?? []) } } }.fixedSize()
                    } else {
                        Button(b.label) { runner.start(b.run ?? []) }.keyboardShortcut(b.label == shown.buttons.first?.label ? .defaultAction : nil)
                    }
                }.disabled(runner.running)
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
