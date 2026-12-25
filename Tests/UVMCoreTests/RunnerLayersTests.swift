import Foundation
import XCTest
@testable import UVMCore

private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
private let recipes = repo.appendingPathComponent("vmm/recovery/services")
private let base = BaseImage(sha256: String(repeating: "a", count: 64), size: 1, osVersion: "15.8.3", recipe: "r1", layout: BaseImage.hfsKCBoot)

private func temporary(_ name: String) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("\(name)-\(UUID().uuidString.prefix(8))", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func runnerManifest() throws -> BuildManifest {
    try BuildManifest.load(from: repo.appendingPathComponent("examples/runner-recovery/uvm.yaml"))
}

private func spec(_ config: VMConfig, shares: [String] = [], bootArguments: String? = nil) -> DirectBoot.Spec {
    let disks = DirectBoot.startDisks(config: config, shares: shares, workDisk: true).enumerated().map {
        DirectBoot.Disk(path: "/tmp/vm/disk\($0.offset).img", readOnly: $0.element.readOnly)
    }
    return DirectBoot.Spec(uvmStart: URL(fileURLWithPath: "/x/uvm-start"), base: URL(fileURLWithPath: "/b/disk.img"),
                           vmDirectory: URL(fileURLWithPath: "/tmp/vm"), disks: disks, cpus: config.cpuCount,
                           memoryMB: Int(config.memorySize >> 20), systemID: "00", bootArguments: bootArguments,
                           environment: DirectBoot.environment(config: config, disks: disks.count))
}

final class RunnerStartTests: XCTestCase {
    func testRunnerImageStartsWithCodeSigningChecksOff() throws {
        let manifest = try runnerManifest()
        XCTAssertEqual(manifest.services, ["runner"])
        XCTAssertTrue(manifest.layer.writable)
        XCTAssertFalse(manifest.codeSigningChecks)
        var config = manifest.recoveryBuildConfig(base: base)
        config.disks = manifest.recoveryImageDisks(config.disks)
        XCTAssertNil(config.codeSigningChecks)
        let start = spec(config, shares: ["uvm-runner"])
        let env = start.startEnvironment(eventsFD: 3)
        XCTAssertNil(env["UVM_VMM_AMFI"])
        XCTAssertNil(env["UVM_VMM_SECURE"])
        XCTAssertEqual(env["MORE_BOOT_ARGS"], "uvm.layers=3")
        XCTAssertFalse(env.values.contains { $0.contains("amfi") }, "kcboot adds amfi_get_out_of_my_way=1 only when no boot argument names amfi")
        XCTAssertTrue(start.codeSigningChecksOff(inherited: [:]))
        XCTAssertTrue(start.codeSigningChecksOff(inherited: ["UVM_VMM_AMFI": "0"]))
        XCTAssertFalse(start.codeSigningChecksOff(inherited: ["UVM_VMM_AMFI": "1"]), "uvm run --code-signing-checks")
        XCTAssertFalse(spec(config, bootArguments: "serial=0 amfi=3").codeSigningChecksOff(inherited: [:]))

        config.codeSigningChecks = true
        XCTAssertEqual(spec(config).startEnvironment(eventsFD: 3)["UVM_VMM_AMFI"], "1")
        XCTAssertFalse(spec(config).codeSigningChecksOff(inherited: [:]))
        config.codeSigningChecks = nil
        config.base?.secure = true
        XCTAssertEqual(spec(config).startEnvironment(eventsFD: 3)["UVM_VMM_SECURE"], "1")
        XCTAssertFalse(spec(config).codeSigningChecksOff(inherited: [:]))
    }

    func testNothingOfTheRunnerAsksForCodeSigningChecks() throws {
        let fm = FileManager.default
        var checked = 0
        for top in ["cmd", "internal", "examples", "guest", "recovery/guest", "recovery/layer.sh"] {
            let start = repo.appendingPathComponent("runner/" + top)
            let files = (fm.enumerator(at: start, includingPropertiesForKeys: [.isRegularFileKey])?.allObjects as? [URL]) ?? [start]
            for url in files {
                guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      let text = try? String(contentsOf: url, encoding: .utf8)
                else { continue }
                checked += 1
                for word in ["UVM_VMM_AMFI", "UVM_VMM_SECURE", "code-signing-checks", "codeSigningChecks"] {
                    XCTAssertFalse(text.contains(word), "\(url.path) names \(word)")
                }
            }
        }
        XCTAssertGreaterThan(checked, 10)
        let pool = try JSONSerialization.jsonObject(with: Data(contentsOf: repo.appendingPathComponent("runner/examples/recovery.json"))) as? [String: Any]
        for p in pool?["pools"] as? [[String: Any]] ?? [] {
            XCTAssertNil(p["env"])
            XCTAssertFalse(((p["extraArgs"] as? [String]) ?? []).contains { $0.contains("code-signing") || $0.contains("amfi") })
        }
    }

    func testDisksOfAStart() throws {
        var plain = VMConfig()
        plain.disks = [DiskSpec(name: "uvmdata", size: 1, readOnly: true)]
        XCTAssertEqual(DirectBoot.startDisks(config: plain, shares: ["s"], workDisk: true),
                       [.init(.image("uvmdata"), readOnly: true), .init(.share("s"), readOnly: true), .init(.work, readOnly: false)])
        XCTAssertEqual(DirectBoot.startDisks(config: plain, shares: [], workDisk: false), [.init(.image("uvmdata"), readOnly: true)])
        XCTAssertEqual(DirectBoot.environment(config: plain, disks: 2), ["MORE_BOOT_ARGS": "uvm.layers=2"])
        XCTAssertEqual(DirectBoot.environment(config: plain, disks: 0), [:])

        var building = plain
        building.disks = [DiskSpec(name: "uvmdata", size: 1)]
        building.services = ["runner"]
        XCTAssertEqual(DirectBoot.startDisks(config: building, shares: [], workDisk: true),
                       [.init(.image("uvmdata"), readOnly: false), .init(.services, readOnly: true)],
                       "a build writes its layer in place and gets no work disk")

        let manifest = try runnerManifest()
        var runner = manifest.recoveryBuildConfig(base: base)
        runner.disks = manifest.recoveryImageDisks(runner.disks)
        XCTAssertEqual(runner.disks, [DiskSpec(name: "actions-runner", size: 4 << 30, readOnly: false, ephemeral: true)])
        XCTAssertEqual(DirectBoot.startDisks(config: runner, shares: ["uvm-runner"], workDisk: true),
                       [.init(.clone("actions-runner"), readOnly: false), .init(.services, readOnly: true), .init(.share("uvm-runner"), readOnly: true)])

        var two = runner
        two.disks.insert(DiskSpec(name: "tools", size: 1, readOnly: true), at: 0)
        two.services = nil
        XCTAssertEqual(DirectBoot.startDisks(config: two, shares: [], workDisk: true),
                       [.init(.image("tools"), readOnly: true), .init(.clone("actions-runner"), readOnly: false)])
    }

    func testImageDisksOnceBuilt() throws {
        var m = try BuildManifest.parse("from: recovery\nlayer: {name: tools}\n", baseDirectory: repo)
        let disks = [DiskSpec(name: "tools", size: 5)]
        XCTAssertEqual(m.recoveryImageDisks(disks), [DiskSpec(name: "tools", size: 5, readOnly: true)])
        m.layer.writable = true
        XCTAssertEqual(m.recoveryImageDisks(disks), [DiskSpec(name: "tools", size: 5, readOnly: false, ephemeral: true)])
        let c = m.recoveryBuildConfig(base: base)
        XCTAssertNil(c.services)
        XCTAssertEqual(c.disks, [DiskSpec(name: "tools", size: 2 << 30)])
        XCTAssertEqual(c.defaultUser, "root")
        XCTAssertEqual(c.arch, Arch.amd64)
    }

    func testRecoveryBaseTakesOnlyReadOnlyFoldersByName() throws {
        XCTAssertNil(DirectBoot.sharesRefusal([try Share.parse("/tmp/config:uvm-runner:ro")]))
        XCTAssertNil(DirectBoot.sharesRefusal([]))
        XCTAssertEqual(DirectBoot.sharesRefusal([try Share.parse("/tmp/config:uvm-runner")]), DirectBoot.volumesRefusal)
        XCTAssertEqual(DirectBoot.sharesRefusal([try Share.parse("/tmp/src:/src:ro")]), DirectBoot.volumesRefusal)
    }
}

final class ManifestServicesTests: XCTestCase {
    func testParse() throws {
        let m = try BuildManifest.parse("from: recovery\nservices: [runner, keychain]\nlayer: {name: x, writable: yes}\n", baseDirectory: repo)
        XCTAssertEqual(m.services, ["runner", "keychain"])
        XCTAssertTrue(m.layer.writable)
        let plain = try BuildManifest.parse("from: recovery\nlayer: {name: x}\n", baseDirectory: repo)
        XCTAssertEqual(plain.services, [])
        XCTAssertFalse(plain.layer.writable)
        for bad in ["from: ipsw:latest\nservices: [runner]\n", "from: recovery\nservices: runner\n",
                    "from: recovery\nservices: [runner, runner]\n", "from: recovery\nservices: [../x]\n",
                    "from: recovery\nlayer: {name: uvm-services}\n", "from: recovery\nlayer: {writable: maybe}\n"] {
            XCTAssertThrowsError(try BuildManifest.parse(bad, baseDirectory: repo), bad) { XCTAssertEqual(($0 as? UVMError)?.code, .usage, bad) }
        }
    }

    func testConfigCarriesOnlyNames() throws {
        var config = VMConfig()
        let bare = String(decoding: try JSONEncoder().encode(config), as: UTF8.self)
        XCTAssertFalse(bare.contains("services"))
        config.services = ["runner"]
        config.disks = [DiskSpec(name: "a", size: 1, readOnly: false, ephemeral: true), DiskSpec(name: "b", size: 1, readOnly: true)]
        let decoded = try JSONDecoder().decode(VMConfig.self, from: JSONEncoder().encode(config))
        XCTAssertEqual(decoded.services, ["runner"])
        XCTAssertEqual(decoded.disks, config.disks)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(DiskSpec(name: "b", size: 1)), as: UTF8.self).contains("ephemeral"))
        XCTAssertNil(try JSONDecoder().decode(DiskSpec.self, from: Data(#"{"name":"x","readOnly":true}"#.utf8)).ephemeral)
    }

    func testPushRefusesAnEmbeddedServiceLayer() throws {
        var config = VMConfig()
        config.base = base
        config.services = ["runner"]
        config.disks = [DiskSpec(name: "actions-runner", size: 1, readOnly: false, ephemeral: true)]
        XCTAssertNoThrow(try PushPolicy.check(config: config))
        config.disks.append(DiskSpec(name: ServiceLayers.volumeName, size: 1, readOnly: true))
        XCTAssertThrowsError(try PushPolicy.check(config: config)) { XCTAssertEqual(($0 as? UVMError)?.tag, "service-layer") }
        XCTAssertThrowsError(try ImageTransfer.validateDisks(config.disks)) { XCTAssertEqual(($0 as? UVMError)?.tag, "service-layer") }
        config.disks.removeLast()
        config.base?.kind = "host-image"
        XCTAssertThrowsError(try PushPolicy.check(config: config)) { XCTAssertEqual(($0 as? UVMError)?.tag, "local-base") }
    }
}

final class ServiceLayerTests: XCTestCase {
    private func system(_ labels: [String], folder: String = "LaunchDaemons", in root: URL) throws {
        let dir = root.appendingPathComponent("System/Library/\(folder)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for (i, label) in labels.enumerated() {
            let data = try PropertyListSerialization.data(fromPropertyList: ["Label": label, "Program": "/usr/libexec/\(i)"], format: .xml, options: 0)
            try data.write(to: dir.appendingPathComponent("\(label).plist"))
        }
    }

    private func layer(_ out: URL) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: out.appendingPathComponent("uvm-layer.json"))) as! [String: Any]
    }

    func testRunnerRecipe() throws {
        let dir = try temporary("svc")
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("root"), out = dir.appendingPathComponent("layer")
        try system(["com.apple.securityd", "com.apple.trustd", "com.apple.bsd.dirhelper", "com.apple.configd"], in: root)
        let services = try ServiceLayers.make(root: root, out: out, names: ["runner"], recipes: recipes)
        XCTAssertEqual(services, ["jobs/com.apple.securityd.plist", "jobs/com.apple.trustd.plist", "jobs/com.apple.bsd.dirhelper.plist"])
        let d = try layer(out)
        XCTAssertEqual(d["order"] as? Int, 10)
        XCTAssertEqual(d["services"] as? [String], services)
        XCTAssertEqual(d["path"] as? [String], [])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: out.appendingPathComponent("jobs").path).sorted(),
                       ["com.apple.bsd.dirhelper.plist", "com.apple.securityd.plist", "com.apple.trustd.plist"])
        XCTAssertEqual(try Data(contentsOf: out.appendingPathComponent("jobs/com.apple.trustd.plist")),
                       try Data(contentsOf: root.appendingPathComponent("System/Library/LaunchDaemons/com.apple.trustd.plist")))
        XCTAssertThrowsError(try ServiceLayers.make(root: root, out: out, names: ["runner"], recipes: recipes), "the folder has to be new")
    }

    func testEveryRecipe() throws {
        let dir = try temporary("svc-all")
        defer { try? FileManager.default.removeItem(at: dir) }
        let names = ServiceLayers.available(in: recipes)
        XCTAssertTrue(names.contains("runner") && names.contains("network"), "\(names)")
        let labels = try Set(names.flatMap { try ServiceLayers.recipe($0, in: recipes).jobs })
        let root = dir.appendingPathComponent("root")
        try system(labels.sorted(), folder: "LaunchDaemons.uvm-disabled", in: root)
        for name in names {
            let out = dir.appendingPathComponent(name)
            let services = try ServiceLayers.make(root: root, out: out, names: [name], recipes: recipes)
            let d = try layer(out)
            XCTAssertTrue(!services.isEmpty || !(d["path"] as! [String]).isEmpty, name)
            for path in d["path"] as! [String] {
                for f in try FileManager.default.contentsOfDirectory(atPath: out.appendingPathComponent(path).path) {
                    XCTAssertTrue(FileManager.default.isExecutableFile(atPath: out.appendingPathComponent(path).appendingPathComponent(f).path), f)
                }
            }
            for path in services {
                let job = try PropertyListSerialization.propertyList(from: Data(contentsOf: out.appendingPathComponent(path)), format: nil) as! [String: Any]
                XCTAssertNotNil(job["Label"] as? String)
                for arg in job["ProgramArguments"] as? [String] ?? [] {
                    XCTAssertFalse(arg.contains("@"), arg)
                    if arg.hasPrefix("/Volumes/") {
                        let inside = String(arg.dropFirst("/Volumes/\(ServiceLayers.volumeName)/".count))
                        XCTAssertTrue(arg.hasPrefix("/Volumes/\(ServiceLayers.volumeName)/"), arg)
                        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: out.appendingPathComponent(inside).path), arg)
                    }
                }
            }
        }
    }

    func testAllGivesEveryJobTheBaseKeepsSwitchedOff() throws {
        let dir = try temporary("svc-every")
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("root")
        let off = try ServiceLayers.recipe("network", in: recipes).jobs + ["com.apple.trustd"]
        try system(off, folder: "LaunchDaemons.uvm-disabled", in: root)
        try system(["com.github.uvm.agent"], in: root)
        XCTAssertEqual(try ServiceLayers.resolve(["all"], in: recipes), ["network", "all"], "configd takes the route away; network puts it back")
        let services = try ServiceLayers.make(root: root, out: dir.appendingPathComponent("l"), names: ["all", "network"], recipes: recipes)
        XCTAssertEqual(Set(services), Set((off + ["com.github.uvm.network"]).map { "jobs/\($0).plist" }),
                       "every switched-off job once, none of the base's own, and the network recipe's own files")
        XCTAssertEqual(services.count, off.count + 1)

        let old = dir.appendingPathComponent("old")
        try system(["com.apple.trustd"], in: old)
        XCTAssertThrowsError(try ServiceLayers.make(root: old, out: dir.appendingPathComponent("n"), names: ["all"], recipes: recipes)) {
            XCTAssertTrue("\($0)".contains("keeps no jobs switched off"), "\($0)")
        }
        XCTAssertThrowsError(try ServiceLayers.resolve(["nothing"], in: recipes)) { XCTAssertTrue("\($0)".contains(", all"), "\($0)") }
        XCTAssertNoThrow(try BuildManifest.parse("from: recovery\nservices: [all]\nlayer: {name: x}\n", baseDirectory: repo))

        let k = try ServiceLayers.cacheKey(base: base, names: ["all"], recipes: recipes)
        var otherRecipe = base
        otherRecipe.recipe = "r2"
        XCTAssertNotEqual(try ServiceLayers.cacheKey(base: otherRecipe, names: ["all"], recipes: recipes), k,
                          "which jobs are switched off is the base recipe's choice")
        XCTAssertEqual(try ServiceLayers.cacheKey(base: base, names: ["all", "network"], recipes: recipes), k, "all brings network along")
    }

    func testNeedsComeFirstAndOnce() throws {
        let dir = try temporary("svc-needs")
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("root")
        try system(["com.apple.MobileFileIntegrity", "com.apple.trustd", "com.apple.bsd.dirhelper", "com.apple.securityd"], in: root)
        XCTAssertEqual(try ServiceLayers.resolve(["keychain", "code-signing"], in: recipes), ["code-signing", "keychain"])
        let services = try ServiceLayers.make(root: root, out: dir.appendingPathComponent("l"), names: ["keychain", "code-signing"], recipes: recipes)
        XCTAssertEqual(services.map { String($0.split(separator: "/")[1]) },
                       ["MobileFileIntegrity", "trustd", "bsd.dirhelper", "securityd"].map { "com.apple.\($0).plist" })
        XCTAssertEqual(try ServiceLayers.resolve(["disk-images"], in: recipes), ["network", "disk-images"])
    }

    func testMissingJobsAndRecipes() throws {
        let dir = try temporary("svc-missing")
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("root"), out = dir.appendingPathComponent("l")
        try system(["com.apple.trustd"], in: root)
        XCTAssertThrowsError(try ServiceLayers.make(root: root, out: out, names: ["code-signing"], recipes: recipes)) {
            XCTAssertTrue("\($0)".contains("com.apple.MobileFileIntegrity"), "\($0)")
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        XCTAssertThrowsError(try ServiceLayers.resolve(["nothing"], in: recipes)) { XCTAssertTrue("\($0)".contains("there are accounts"), "\($0)") }

        let mine = dir.appendingPathComponent("recipes")
        try FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
        try #"{"why": "a", "needs": ["b"]}"#.write(to: mine.appendingPathComponent("a.json"), atomically: true, encoding: .utf8)
        try #"{"why": "b", "needs": ["a"]}"#.write(to: mine.appendingPathComponent("b.json"), atomically: true, encoding: .utf8)
        try #"{"why": "c", "extra": 1}"#.write(to: mine.appendingPathComponent("c.json"), atomically: true, encoding: .utf8)
        try #"{"needs": []}"#.write(to: mine.appendingPathComponent("d.json"), atomically: true, encoding: .utf8)
        try #"{"why": "e", "own": ["../x"]}"#.write(to: mine.appendingPathComponent("e.json"), atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try ServiceLayers.resolve(["a"], in: mine)) { XCTAssertTrue("\($0)".contains("needs itself"), "\($0)") }
        for bad in ["c", "d", "e"] { XCTAssertThrowsError(try ServiceLayers.recipe(bad, in: mine), bad) }
    }

    func testOwnFilesPointAtTheLayer() throws {
        let dir = try temporary("svc-own")
        defer { try? FileManager.default.removeItem(at: dir) }
        let root = dir.appendingPathComponent("root"), out = dir.appendingPathComponent("l")
        try system(try ServiceLayers.recipe("network", in: recipes).jobs, in: root)
        let services = try ServiceLayers.make(root: root, out: out, names: ["network", "accounts"], recipes: recipes)
        XCTAssertEqual(services.last, "jobs/com.github.uvm.network.plist")
        let job = try String(contentsOf: out.appendingPathComponent("jobs/com.github.uvm.network.plist"), encoding: .utf8)
        XCTAssertTrue(job.contains("/Volumes/uvm-services/bin/network.sh"))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: out.appendingPathComponent("bin/network.sh").path))
        XCTAssertTrue(FileManager.default.isExecutableFile(atPath: out.appendingPathComponent("commands/uvm-adduser").path))
        XCTAssertEqual(try layer(out)["path"] as? [String], ["commands"])
    }

    func testCacheKey() throws {
        let k = try ServiceLayers.cacheKey(base: base, names: ["runner"], recipes: recipes)
        XCTAssertEqual(k.count, 64)
        var otherRecipe = base
        otherRecipe.recipe = "r2"
        otherRecipe.layout = nil
        XCTAssertEqual(try ServiceLayers.cacheKey(base: otherRecipe, names: ["runner"], recipes: recipes), k,
                       "the jobs are Apple's files, the same whatever uvm's recipe for the base")
        var otherFile = base
        otherFile.sha256 = String(repeating: "b", count: 64)
        XCTAssertNotEqual(try ServiceLayers.cacheKey(base: otherFile, names: ["runner"], recipes: recipes), k)
        XCTAssertNotEqual(try ServiceLayers.cacheKey(base: base, names: ["runner", "settings"], recipes: recipes), k)

        let dir = try temporary("svc-key")
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("services")
        try FileManager.default.copyItem(at: recipes, to: copy)
        let n = try ServiceLayers.cacheKey(base: base, names: ["network"], recipes: copy)
        XCTAssertEqual(try ServiceLayers.cacheKey(base: base, names: ["network"], recipes: recipes), n)
        try "#!/bin/bash\n".write(to: copy.appendingPathComponent("network/network.sh"), atomically: true, encoding: .utf8)
        XCTAssertNotEqual(try ServiceLayers.cacheKey(base: base, names: ["network"], recipes: copy), n)
    }
}
