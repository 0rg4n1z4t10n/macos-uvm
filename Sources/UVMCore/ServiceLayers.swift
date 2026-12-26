import Foundation

/// Layers of Apple's services (vmm/recovery/services, vmm/guest/README.md "Apple's services as layers"). Each Mac
/// makes them from the base it made itself, as vmm/recovery/service-layer.py does; an image names them and never
/// carries them, since they hold copies of Apple's job files.
public enum ServiceLayers {
    public static let volumeName = "uvm-services"
    public static let order = 10
    /// Not a file: every job the base keeps switched off, recovery's full list (vmm/hostbase/base-spec.sh).
    public static let all = "all"
    static let fields: Set<String> = ["why", "needs", "jobs", "own", "commands", "try", "cost"]

    public struct Recipe: Equatable, Sendable {
        public var why: String
        public var needs: [String]
        public var jobs: [String]
        public var own: [String]
        public var commands: [String]
    }

    /// Recipe names as a manifest gives them: services/NAME.json beside the others.
    public static func validate(names: [String]) throws {
        var seen = Set<String>()
        for name in names {
            guard !name.isEmpty, name.count <= 64, !name.hasPrefix("."),
                  name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") })
            else { throw UVMError.usage("services: '\(name)' is not a recipe name (letters, digits, '-', '_', '.')") }
            guard seen.insert(name).inserted else { throw UVMError.usage("services: '\(name)' is listed twice") }
        }
    }

    public static func available(in recipes: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: recipes.path)) ?? [])
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }
            .map { String($0.dropLast(5)) }
            .sorted()
    }

    public static func recipe(_ name: String, in recipes: URL) throws -> Recipe {
        try validate(names: [name])
        if name == all {
            return Recipe(why: "every job of Apple's that the base keeps switched off; configd among them takes away the route and resolv.conf, which network puts back",
                          needs: ["network"], jobs: [], own: [], commands: [])
        }
        let url = recipes.appendingPathComponent(name + ".json")
        guard let data = try? Data(contentsOf: url) else {
            throw UVMError("no service recipe \(name); there are " + (available(in: recipes) + [all]).joined(separator: ", "), code: .notFound)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(object.keys).isSubset(of: fields), let why = object["why"] as? String, !why.isEmpty
        else { throw UVMError("service recipe \(name).json: unknown or missing fields") }
        func list(_ key: String) throws -> [String] {
            guard let value = object[key] else { return [] }
            guard let items = value as? [String] else { throw UVMError("service recipe \(name).json: \(key) is not a list of names") }
            for item in items where key != "jobs" && (item.isEmpty || item.contains("/") || item.hasPrefix(".")) {
                throw UVMError("service recipe \(name).json: \(key) names \(item), not a file beside it")
            }
            return items
        }
        return Recipe(why: why, needs: try list("needs"), jobs: try list("jobs"), own: try list("own"), commands: try list("commands"))
    }

    /// The names with the recipes they need, each once, a recipe's needs before it.
    public static func resolve(_ names: [String], in recipes: URL) throws -> [String] {
        func walk(_ names: [String], _ seen: [String]) throws -> [String] {
            var out: [String] = []
            for name in names {
                if seen.contains(name) { throw UVMError("service recipe \(name) needs itself") }
                for n in try walk(try recipe(name, in: recipes).needs, seen + [name]) + [name] where !out.contains(n) {
                    out.append(n)
                }
            }
            return out
        }
        return try walk(names, [])
    }

    /// Apple's jobs of a mounted system by label: LaunchDaemons first, then those a base keeps switched off.
    public static func appleJobs(root: URL) -> [String: URL] {
        jobs(in: "LaunchDaemons", root: root).merging(switchedOff(root: root)) { first, _ in first }
    }

    /// The jobs a base keeps switched off, by label: all of recovery's for the direct-boot base.
    public static func switchedOff(root: URL) -> [String: URL] {
        jobs(in: "LaunchDaemons.uvm-disabled", root: root)
    }

    private static func jobs(in folder: String, root: URL) -> [String: URL] {
        var jobs: [String: URL] = [:]
        let dir = root.appendingPathComponent("System/Library/\(folder)")
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".plist") }.sorted()
        for name in names {
            let url = dir.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let label = job["Label"] as? String, jobs[label] == nil
            else { continue }
            jobs[label] = url
        }
        return jobs
    }

    /// The layer's uvm-layer.json: services load before the image's own layers (order 100) and come first in PATH.
    public static func descriptor(services: [String], commands: Bool) -> Data {
        let object: [String: Any] = ["order": order, "services": services, "path": commands ? ["commands"] : []]
        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
    }

    /// Writes the layer's files into `out` (a new folder) from the system mounted at `root`; returns its services.
    @discardableResult
    public static func make(root: URL, out: URL, names: [String], recipes: URL, volume: String = volumeName) throws -> [String] {
        let fm = FileManager.default
        let chosen = try resolve(names, in: recipes).map { ($0, try recipe($0, in: recipes)) }
        let found = appleJobs(root: root)
        var labels: [String] = []
        for (name, r) in chosen {
            var wanted = r.jobs
            if name == all {
                wanted = switchedOff(root: root).keys.sorted()
                if wanted.isEmpty { throw UVMError("services: all: the base keeps no jobs switched off (System/Library/LaunchDaemons.uvm-disabled)", code: .notFound) }
            }
            for label in wanted where !labels.contains(label) { labels.append(label) }
        }
        let missing = labels.filter { found[$0] == nil }
        if !missing.isEmpty { throw UVMError("the base has no job " + missing.joined(separator: ", "), code: .notFound) }
        guard !fm.fileExists(atPath: out.path) else { throw UVMError.alreadyExists(out.path) }
        let jobs = out.appendingPathComponent("jobs", isDirectory: true)
        try fm.createDirectory(at: jobs, withIntermediateDirectories: true)
        var services: [String] = []
        for label in labels {
            let target = jobs.appendingPathComponent(label + ".plist")
            try Data(contentsOf: found[label]!).write(to: target)
            try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
            services.append("jobs/\(label).plist")
        }
        for (name, r) in chosen {
            for f in r.own {
                let source = recipes.appendingPathComponent(name).appendingPathComponent(f)
                let dir = out.appendingPathComponent(f.hasSuffix(".plist") ? "jobs" : "bin", isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let text = try String(contentsOf: source, encoding: .utf8).replacingOccurrences(of: "@LAYER@", with: "/Volumes/" + volume)
                let target = dir.appendingPathComponent(f)
                try Data(text.utf8).write(to: target)
                try fm.setAttributes([.posixPermissions: mode(of: source)], ofItemAtPath: target.path)
                if f.hasSuffix(".plist") { services.append("jobs/" + f) }
            }
        }
        var commands = false
        for (name, r) in chosen {
            for f in r.commands {
                let source = recipes.appendingPathComponent(name).appendingPathComponent(f)
                let dir = out.appendingPathComponent("commands", isDirectory: true)
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                let target = dir.appendingPathComponent(f)
                try Data(contentsOf: source).write(to: target)
                try fm.setAttributes([.posixPermissions: mode(of: source)], ofItemAtPath: target.path)
                commands = true
            }
        }
        try descriptor(services: services, commands: commands).write(to: out.appendingPathComponent("uvm-layer.json"))
        return services
    }

    private static func mode(of url: URL) throws -> Int {
        ((try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? 0o644) & 0o7777
    }

    /// What makes two service layers the same: Apple's file the base is made of (its job files are Apple's, whatever
    /// uvm's recipe for the base), the recipes with their needs, and every file those recipes take. For `all`, which
    /// jobs the base keeps switched off is uvm's recipe's choice, so that recipe counts too.
    public static func cacheKey(base: BaseImage, names: [String], recipes: URL) throws -> String {
        var parts = ["service-layer/1", volumeName, base.kind, base.sha256]
        for name in try resolve(names, in: recipes) {
            if name == all {
                parts.append(all + ":" + base.recipe)
                continue
            }
            let r = try recipe(name, in: recipes)
            parts.append(name + ":" + Digest.sha256(try Data(contentsOf: recipes.appendingPathComponent(name + ".json"))))
            for f in r.own + r.commands {
                parts.append(name + "/" + f + ":" + Digest.sha256(try Data(contentsOf: recipes.appendingPathComponent(name).appendingPathComponent(f))))
            }
        }
        return String(Digest.sha256(Data(parts.joined(separator: "\n").utf8)).dropFirst("sha256:".count))
    }
}
