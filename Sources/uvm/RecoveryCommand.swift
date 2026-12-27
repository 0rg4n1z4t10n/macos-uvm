import ArgumentParser
import Foundation
import UVMCore

struct RecoveryCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "recovery",
        abstract: "The macOS versions that `from: recovery:VERSION` can name.",
        subcommands: [Add.self, List.self, Base.self])

    struct Base: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Apple silicon: make the base from Apple's restore image and keep it as an image.",
            discussion: """
            Downloads about 1.7 GB from Apple the first time (the kernel and the recovery system of the macOS that uvm's VMM was
            checked with) and keeps about 5.5 GB in uvm's cache and 3 GB as the image. No administrator password.
            `uvm run recovery:arm64 -- COMMAND` then runs a command in it. The image holds Apple's files: it is never pushed.
            """)

        @Argument(help: "Name for the image.") var image: String = RecoveryBase.arm64Reference
        @Option(name: .long, help: "A folder where uvm-start --make-base already ran (base.img and its files): take it, download nothing.")
        var from: String?

        func run() async throws {
            let made = from.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) }
            let ref = try RecoveryBase.makeArm64(store: try openStore(), reference: image, made: made) { Console.info($0) }
            Console.output(ref.description)
            Console.info("ready: uvm run --rm \(ref.description) -- COMMAND")
        }
    }

    struct Add: AsyncParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Add a macOS version from its installer.",
            discussion: """
            For versions that Apple no longer offers. FILE is "Install macOS ….app", InstallAssistant.pkg, InstallESD.dmg,
            or BaseSystem.dmg beside its BaseSystem.chunklist. uvm keeps a copy of the recovery system in it, if Apple's
            signature on it is good; FILE isn't changed and isn't needed afterwards.
            """)

        @Argument(help: "The installer.") var file: String

        func run() async throws {
            #if os(macOS)
            let url = URL(fileURLWithPath: (file as NSString).expandingTildeInPath)
            let entry = try await RecoveryBase.add(url, store: try openStore()) { Console.info($0) }
            Console.output("macOS \(entry.name) is there: from: recovery:\(entry.build)")
            #else
            throw UVMError.usage("recovery-based images run on Intel Macs")
            #endif
        }
    }

    struct List: AsyncParsableCommand {
        static let configuration = CommandConfiguration(commandName: "ls", abstract: "List the versions, newest first.")

        @Option(name: .long, help: "table or json.") var format: OutputFormat = .table

        private struct Row: Encodable {
            var version: String
            var build: String
            var bytes: UInt64
            /// "apple" or "added".
            var source: String
            var here: Bool
        }

        func run() async throws {
            let store = try openStore()
            let folder = store.paths.cache.appendingPathComponent("recovery/apple", isDirectory: true)
            let rows = RecoveryCatalog.entries(with: RecoveryBase.added(store)).map { entry in
                Row(version: entry.version, build: entry.build, bytes: entry.size, source: entry.update == nil ? "added" : "apple",
                    here: FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(entry.sha256).dmg").path))
            }
            switch format {
            case .json: Console.output(String(decoding: try JSON.encoder().encode(rows), as: UTF8.self))
            case .table:
                Table.print(["MACOS", "BUILD", "SIZE", "FROM", "ON THIS MAC"], rows.map {
                    [$0.version, $0.build, ByteSize.format($0.bytes), $0.source == "added" ? "added file" : "Apple", $0.here ? "yes" : "-"]
                })
            }
        }
    }
}
