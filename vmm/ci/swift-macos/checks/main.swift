// Prints what Foundation answers to the things that uvm asks of it: once with our stand-in and once with a real one, for compare.sh and mac.sh.
#if OURS_ON_LINUX
import Small
#else
import Foundation
#endif
#if ALL_ON_LINUX
import FoundationNetworking
#endif
#if os(macOS)
import Compression
import Darwin
#else
import Glibc
#endif

setvbuf(stdout, nil, _IOLBF, 0)
func show(_ name: String, _ value: Any?) { print("\(name): \(value.map { "\($0)" } ?? "nil")") }
func attempt(_ name: String, _ body: () throws -> Any?) { do { show(name, try body()) } catch { show(name, "fails") } }
func ordered(_ value: Any) -> String {
    if let map = value as? [String: Any] { return "{" + map.keys.sorted().map { "\($0): \(ordered(map[$0]!))" }.joined(separator: ", ") + "}" }
    if let list = value as? [Any] { return "[" + list.map(ordered).joined(separator: ", ") + "]" }
    if let data = value as? Data { return data.base64EncodedString() }
    if let number = value as? NSNumber { return number.stringForCheck }
    if let truth = value as? Bool { return truth ? "1.0 1 1 true" : "0.0 0 0 false" }
    return value is NSNull ? "null" : "\(value)"
}
extension NSNumber { var stringForCheck: String { "\(doubleValue) \(int64Value) \(uint64Value) \(boolValue)" } }

let text = " \t one  two\r\nthree ø 𝛑 e\u{301}nd\u{a0}\n"
show("trim", text.trimmingCharacters(in: .whitespaces).debugDescription)
show("trim lines", text.trimmingCharacters(in: .whitespacesAndNewlines).debugDescription)
show("trim set", "xxabcxx".trimmingCharacters(in: CharacterSet(charactersIn: "x")))
show("trim all", "xx".trimmingCharacters(in: CharacterSet(charactersIn: "x")).debugDescription)
show("trim others", "..ab-9..".trimmingCharacters(in: CharacterSet.decimalDigits.inverted))
show("split by text", "a, b, , c".components(separatedBy: ", "))
show("split by set", "a b\tc  d".components(separatedBy: CharacterSet.whitespaces))
show("replace", "a//b//c".replacingOccurrences(of: "//", with: "/"))
show("replace one by more", "aaa".replacingOccurrences(of: "a", with: "ab"))
let tar = "/dev/disk3s1 on /Volumes/x (hfs, on)"
show("find", tar.range(of: " on ").map { String(tar[$0.upperBound...]) })
show("find last", tar.range(of: "on", options: .backwards).map { String(tar[$0.upperBound...]) })
show("find in a part", tar.range(of: "on", range: tar.index(tar.startIndex, offsetBy: 20)..<tar.endIndex).map { tar.distance(from: tar.startIndex, to: $0.lowerBound) })
show("find by pattern", "vm-12.3 build".range(of: "[0-9]+\\.[0-9]+", options: .regularExpression).map { String("vm-12.3 build"[$0]) })
show("find nothing", tar.range(of: "zzz"))
show("contains", tar.contains("Volumes"))
show("format", String(format: "%5.2f|%-6d|%06x|%lld|%s|%%", 3.14159, 42, 255, Int64.max, ("text" as String).withCString { strdup($0)! }))
show("pad", "ab".padding(toLength: 6, withPad: ".-", startingAt: 0) + "|" + "abcdef".padding(toLength: 3, withPad: " ", startingAt: 0))
for (pattern, sample) in [("^([-+]?)(0|[1-9][0-9_]*)$", "12_000"), ("(\\w+)=(x)?(\\w*)", "ø one=two"), ("^$", ""), ("a.c", "xa\u{1F600}c"), ("(?i)HFS", "is hfs")] {
    let found = try NSRegularExpression(pattern: pattern, options: []).firstMatch(in: sample, options: [], range: NSRange(location: 0, length: sample.utf16.count))
    show("pattern \(pattern)", found.map { m in (0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "-" : "\(m.range(at: $0).location)+\(m.range(at: $0).length)" } })
}
attempt("bad pattern") { try NSRegularExpression(pattern: "(", options: []) }

let json = #"{"s": "a\/b \u00e9 \ud83d\ude00", "i": 42, "n": -7, "big": 18446744073709551615, "d": 1.5, "e": 1e3, "t": true, "f": false, "z": null, "l": [1, "2", [], {}], "m": {"k": "v"}}"#
let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
show("json", ordered(object))
attempt("json that ends early") { try JSONSerialization.jsonObject(with: Data("{\"a\": ".utf8)) }
attempt("json with rest") { try JSONSerialization.jsonObject(with: Data("{} x".utf8)) }
attempt("json with invalid text") { try JSONSerialization.jsonObject(with: Data([0x22, 0xff, 0x22])) }
func written(_ value: Any, _ options: JSONSerialization.WritingOptions) throws -> String { String(decoding: try JSONSerialization.data(withJSONObject: value, options: options), as: UTF8.self) }
let map: [String: Any] = ["b": 1, "B": 2.5, "a10": true, "a9": false, "a/b": "x/y\"\\\n\u{1}\u{7f}é😀\u{2028}", "c": 0.5, "Z": -3, "_": [1, [2]], "src-dir": UInt64.max, "src": Int64.min, "srcDir": NSNull(), "x01": 1, "x1": 2, "x1a": 3, "x": 4, "X": 5, "id2-1": 6, "id10": 7, "e": 1e21, "f": 100.0]
attempt("write json") { try written(map, [.sortedKeys]) }
attempt("write json, slashes kept") { try written(["a/b": ["c/d"]], [.sortedKeys, .withoutEscapingSlashes]) }
attempt("write json, pretty") { try written(["a": 1, "b": [1, 2], "c": ["d": "e"], "g": [Any](), "h": [String: Any]()] as [String: Any], [.sortedKeys, .prettyPrinted]) }

struct Record: Codable { var name = "a/b", size: UInt64 = 5, when = Date(timeIntervalSince1970: 1_700_000_000.25), blob = Data([1, 2, 255]), ratio = 0.1, tags = ["x": 1, "b": 2], none: Int?, url = URL(string: "https://example.org/a%20b?c=d")! }
let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
show("record", String(decoding: try encoder.encode(Record()), as: UTF8.self))
encoder.dateEncodingStrategy = .iso8601
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
show("record, ISO dates", String(decoding: try encoder.encode(Record()), as: UTF8.self))

show("ISO date", ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 1_700_000_000)))
show("ISO date read", ISO8601DateFormatter().date(from: "2024-02-29T12:00:00Z")?.timeIntervalSince1970)
show("ISO date with an offset", ISO8601DateFormatter().date(from: "2024-02-29T12:00:00+02:00")?.timeIntervalSince1970)
show("no ISO date", ISO8601DateFormatter().date(from: "yesterday"))
show("bytes found", Data("abcabc".utf8).range(of: Data("ca".utf8)))
show("bytes found in a slice", Data("abcabc".utf8)[2...].range(of: Data("bc".utf8)))
show("base64", [Data(base64Encoded: "aGk=")?.count ?? -1, Data(base64Encoded: "aGk")?.count ?? -1, Data(base64Encoded: "a Gk=")?.count ?? -1])
struct Said: LocalizedError { var errorDescription: String? { "said" } }
show("error's words", (Said() as Error).localizedDescription)

for s in ["https://ghcr.io/v2/a/b/blobs/uploads/?digest=sha256:ab%3Acd&x=1#f", "http://[::1]:5000/v2/", "/v2/x?y", "https://u:p@h:1/%7Ea/../b/./c", "", "a b", "https://h/ü"] {
    let u = URL(string: s)
    show("url \(s)", [u?.absoluteString, u?.scheme, u?.host, u?.port.map { "\($0)" }, u?.path, u?.query, u?.lastPathComponent, u?.pathExtension].map { $0 ?? "-" })
}
let base = URL(string: "https://h:8/v2/a")!
show("url from a base", ["/x?y=z", "b/c", "https://o/", "?q"].map { URL(string: $0, relativeTo: base)?.absoluteURL.absoluteString ?? "-" })
var parts = URLComponents(string: "https://h/v2/t?a=b&c")!
parts.queryItems = (parts.queryItems ?? []) + [URLQueryItem(name: "scope", value: "repository:a/b:pull,push"), URLQueryItem(name: "s p", value: "+&=é")]
show("url with a query", parts.url?.absoluteString)
let file = URL(fileURLWithPath: "/tmp/a b/../c.tar.gz")
show("file url", [file.absoluteString, file.path, file.standardizedFileURL.path, file.deletingLastPathComponent().path, file.deletingPathExtension().lastPathComponent, file.appendingPathComponent("d/e").path, file.appendingPathExtension("z").path])
show("file url from a base", URL(fileURLWithPath: "../x", relativeTo: URL(fileURLWithPath: "/a/b/", isDirectory: true)).standardizedFileURL.path)

#if os(macOS) || ALL_ON_LINUX
let fm = FileManager.default, work = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try? fm.removeItem(at: work)
try fm.createDirectory(at: work.appendingPathComponent("sub/deep"), withIntermediateDirectories: true)
let one = work.appendingPathComponent("one.txt")
try Data("hello\nworld\n".utf8).write(to: one)
try Data("x".utf8).write(to: work.appendingPathComponent("sub/deep/two"), options: .atomic)
try fm.setAttributes([.posixPermissions: 0o640, .modificationDate: Date(timeIntervalSince1970: 1_600_000_000)], ofItemAtPath: one.path)
try fm.createSymbolicLink(atPath: work.appendingPathComponent("link").path, withDestinationPath: "one.txt")
let attributes = try fm.attributesOfItem(atPath: one.path)
show("size", (attributes[.size] as? NSNumber)?.uint64Value)
show("mode", (attributes[.posixPermissions] as? NSNumber)?.intValue)
show("date", (attributes[.modificationDate] as? Date)?.timeIntervalSince1970)
show("kind", (attributes[.type] as? FileAttributeType) == .typeRegular)
var isFolder: ObjCBool = false
show("folder there", fm.fileExists(atPath: work.path, isDirectory: &isFolder) && isFolder.boolValue)
show("list", try fm.contentsOfDirectory(atPath: work.path).sorted())
show("list, urls", try fm.contentsOfDirectory(at: work, includingPropertiesForKeys: nil).map(\.lastPathComponent).sorted())
show("all below", fm.subpaths(atPath: work.path)?.sorted())
show("walk", fm.enumerator(at: work, includingPropertiesForKeys: [.isRegularFileKey]).map { e in e.compactMap { ($0 as? URL)?.lastPathComponent }.sorted() })
let values = try one.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isDirectoryKey, .contentModificationDateKey])
show("values", "\(values.fileSize ?? -1) \(values.isRegularFile ?? false) \(values.isDirectory ?? true) \(values.contentModificationDate?.timeIntervalSince1970 ?? 0)")
show("link to", try fm.destinationOfSymbolicLink(atPath: work.appendingPathComponent("link").path))
try fm.copyItem(at: one, to: work.appendingPathComponent("copy"))
try fm.moveItem(at: work.appendingPathComponent("copy"), to: work.appendingPathComponent("moved"))
show("equal", fm.contentsEqual(atPath: one.path, andPath: work.appendingPathComponent("moved").path))
func words(_ name: String, _ body: () throws -> Void) { do { try body(); show(name, "works") } catch { show(name, (error as? CocoaError)?.code.rawValue); fputs("\(error.localizedDescription)\n", stderr) } }
words("read what isn't there") { _ = try Data(contentsOf: work.appendingPathComponent("none")) }
words("copy onto a file") { try fm.copyItem(at: one, to: work.appendingPathComponent("moved")) }
words("remove what isn't there") { try fm.removeItem(at: work.appendingPathComponent("none")) }
words("write into no folder") { try Data().write(to: work.appendingPathComponent("no/where")) }
words("write where not allowed") { try Data().write(to: URL(fileURLWithPath: "/System/none")) }
words("folder that is there") { try fm.createDirectory(at: work, withIntermediateDirectories: false) }

let handle = try FileHandle(forUpdating: one)
show("read part", String(decoding: try handle.read(upToCount: 5) ?? Data(), as: UTF8.self))
show("place", try handle.offset())
try handle.seekToEnd()
try handle.write(contentsOf: Data("!".utf8))
try handle.seek(toOffset: 6)
show("read rest", String(decoding: try handle.readToEnd() ?? Data(), as: UTF8.self).debugDescription)
show("read at the end", try handle.read(upToCount: 5).map { $0.count })
try handle.truncate(atOffset: 3)
try handle.close()
show("cut", try String(contentsOf: one, encoding: .utf8))
show("no file to read", FileHandle(forReadingAtPath: "/none") == nil)

func run(_ arguments: [String], input: String? = nil, folder: URL? = nil, environment: [String: String]? = nil) throws -> String {
    let p = Process(), out = Pipe(), err = Pipe(), source = Pipe()
    p.executableURL = URL(fileURLWithPath: "/bin/sh")
    p.arguments = arguments
    (p.standardOutput, p.standardError, p.standardInput) = (out, err, input == nil ? FileHandle.nullDevice : source)
    if let folder { p.currentDirectoryURL = folder }
    if let environment { p.environment = environment }
    try p.run()
    if let input { source.fileHandleForWriting.write(Data(input.utf8)); try source.fileHandleForWriting.close() }
    let said = out.fileHandleForReading.readDataToEndOfFile(), complained = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return "\(p.terminationStatus) \(p.terminationReason == .exit) \(String(decoding: said, as: UTF8.self).debugDescription) \(String(decoding: complained, as: UTF8.self).debugDescription) \(p.isRunning)"
}
show("program", try run(["-c", "echo a \"$1\"; echo b >&2; exit 3", "x", "ø z"]))
show("program that reads", try run(["-c", "cat; pwd"], input: "in\n", folder: URL(fileURLWithPath: "/usr/lib")))
show("program with its own settings", try run(["-c", "echo $A $HOME"], environment: ["A": "b"]))
show("program that is killed", try run(["-c", "kill -9 $$"]))
show("many programs", try (0..<200).map { try run(["-c", "exit \($0)"]).hasPrefix("\($0) ") }.allSatisfy { $0 })
words("no such program") { let p = Process(); p.executableURL = URL(fileURLWithPath: "/none"); try p.run() }
let sleeper = Process(), ended = DispatchSemaphore(value: 0)
(sleeper.executableURL, sleeper.arguments) = (URL(fileURLWithPath: "/bin/sleep"), ["30"])
sleeper.terminationHandler = { _ in ended.signal() }
try sleeper.run()
show("runs", sleeper.isRunning && sleeper.processIdentifier > 0)
sleeper.terminate()
show("told of its end", ended.wait(timeout: .now() + 10) == .success)
show("how it ended", "\(sleeper.terminationStatus) \(sleeper.terminationReason == .uncaughtSignal)")

show("waits in vain", ended.wait(timeout: .now() + .milliseconds(50)) == .timedOut)
let lock = NSLock(), group = DispatchGroup()
var total = 0
for n in 1...50 {
    group.enter()
    Thread.detachNewThread { lock.withLock { total += n }; group.leave() }
}
show("threads done", group.wait(timeout: .now() + 10) == .success)
show("sum", total)
let condition = NSCondition()
var ready = false
DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { condition.lock(); ready = true; condition.broadcast(); condition.unlock() }
condition.lock()
while !ready, condition.wait(until: Date().addingTimeInterval(10)) {}
condition.unlock()
show("woken", ready)
signal(SIGUSR1, SIG_IGN)
let source = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: DispatchQueue.global())
source.setEventHandler { ended.signal() }
source.resume()
usleep(100_000)
kill(getpid(), SIGUSR1)
show("signal", ended.wait(timeout: .now() + 10) == .success)

final class Watcher: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    var got = [String](), size = 0
    let done = DispatchSemaphore(value: 0)
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        got.append("sent on by \(response.statusCode) to \(request.url?.path ?? "-"), secret \(request.value(forHTTPHeaderField: "Authorization") ?? "-")")
        var request = request
        request.setValue(nil, forHTTPHeaderField: "Authorization")
        completionHandler(request.url?.path == "/no" ? nil : request)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        got.append("answer \((response as? HTTPURLResponse)?.statusCode ?? 0)")
        completionHandler((response as? HTTPURLResponse)?.value(forHTTPHeaderField: "x-stop") == nil ? .allow : .cancel)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) { size += data.count }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        got.append("ended \((error as? URLError)?.code.rawValue ?? 0)")
        done.signal()
    }
}
let server = CommandLine.arguments[2]
func request(_ path: String, _ method: String = "GET") -> URLRequest {
    var r = URLRequest(url: URL(string: server + path)!)
    r.httpMethod = method
    r.setValue("secret", forHTTPHeaderField: "Authorization")
    r.setValue("a/b, c", forHTTPHeaderField: "Accept")
    return r
}
func told(_ answer: (Data, URLResponse)) -> String {
    let http = answer.1 as! HTTPURLResponse
    return "\(http.statusCode) \(http.value(forHTTPHeaderField: "X-SAID") ?? "-") \(http.url?.path ?? "-") \(answer.0.count < 200 ? String(decoding: answer.0, as: UTF8.self) : "\(answer.0.count) bytes")"
}
let settings = URLSessionConfiguration.ephemeral
(settings.timeoutIntervalForRequest, settings.httpShouldSetCookies, settings.httpCookieStorage) = (5, false, nil)
let watcher = Watcher(), session = URLSession(configuration: settings, delegate: watcher, delegateQueue: nil)
let finished = DispatchSemaphore(value: 0)
Task.detached {
    for (path, method) in [("/echo?q=%C3%BC", "GET"), ("/gone", "GET"), ("/big", "GET"), ("/head", "HEAD"), ("/moved", "GET"), ("/refused", "GET"), ("/slow", "GET")] {
        do { show("web \(method) \(path)", told(try await session.data(for: request(path, method)))) } catch { show("web \(method) \(path)", (error as? URLError)?.code.rawValue) }
    }
    do { show("web PUT", told(try await session.upload(for: request("/echo", "PUT"), from: Data(repeating: 65, count: 3_000_000)))) } catch { show("web PUT", "\(error)") }
    var post = request("/echo", "POST")
    post.httpBody = Data("body".utf8)
    do { show("web POST", told(try await session.data(for: post))) } catch { show("web POST", "\(error)") }
    do { _ = try await session.data(for: URLRequest(url: URL(string: "http://127.0.0.1:1/")!)) } catch { show("web, nobody there", (error as? URLError)?.code.rawValue) }
    let slow = Task { try await session.data(for: request("/slow")) }
    try? await Task.sleep(nanoseconds: 200_000_000)
    slow.cancel()
    do { _ = try await slow.value; show("web, called off", "came") } catch { show("web, called off", (error as? URLError)?.code == .cancelled || error is CancellationError) }
    finished.signal()
}
show("web done", finished.wait(timeout: .now() + 60) == .success)
for path in ["/big", "/stop", "/moved"] {
    watcher.size = 0
    session.dataTask(with: request(path)).resume()
    show("watched \(path)", watcher.done.wait(timeout: .now() + 20) == .success ? "\(watcher.got) \(watcher.size)" : "nothing")
    watcher.got = []
}
session.finishTasksAndInvalidate()

show("user's folder", NSHomeDirectory() == String(cString: getpwuid(getuid())!.pointee.pw_dir))
show("program's place", Bundle.main.executableURL?.lastPathComponent.isEmpty == false)
show("arguments", ProcessInfo.processInfo.arguments.count)
show("macOS", ProcessInfo.processInfo.operatingSystemVersion.majorVersion)
show("processors", ProcessInfo.processInfo.activeProcessorCount > 0)
show("settings", ProcessInfo.processInfo.environment["HOME"] != nil)
#endif

#if os(macOS)
let deflated = Data(base64Encoded: "7cRXIxUAAAZQO0lmMiKyQxll71T2yiYyUrdcm+xRiKJC2XtlpGGUTWWUtGhQlLJSKHuTn+HlOw+H4EwkuvMQMMYYY4wxxhhjjDHGGGOMMcYYY4wxxhhjjDHGGONtnYSUjJyCkmoH9U6aXbS76egZGJmY97DsZWVj59jHybWfm+cALx+/gKCQ8EERUbFDh8UlJKWOHJWWkZWTV1BUUlZRVVM/pnH8xElNLW0dXT19A0Mj41MmpmbmFpZW1janbe3O2Ds4Op11PneecOGiC9HVzd3D08vbx/eSn39AYFBwSGhY+OUrEZFRV6Njrl2Pjbtx81Z8QuLtO0nJKalp6RmZWdk5uXn5BYVFd4tLSsvuld9/8PBRRWVV9eMnNbV19Q2NTc0tT589b21r73jxsvNV1+s3b9+97+758PHT596+L1/7B759H/zxc2h4ZHTs1/jvPxOTU3//Tc/Mzs0vLC4tr6yurW9s/t8C")!, packed = Data(base64Encoded: "/Td6WFoAAATm1rRGAgAhARYAAAB0L+Wj4C/fARxdADQZSe6N6V/B8PcXRFCFYsMIgtxhE2Az4ZG1aVMlHrpxT6vxiN23j3MhBj5pvwwG7hrsMSGQe6K8/hraci6oOULHSDbWP/z8NhgwDMJE18QtSIMt3+5mF1PcvBV3sTmisObY9WD3bhCmnpy85eCksWCvDm7GiQh3SXGeyy/mZMTIsaThsOUCePXuVcrXzwDti6eShWnG2odxUZXJQiviEUvXOmUzDgU1xbdSM/CchR2j+mKZ8fJK46TM6oGxm33o8cuXk8qePpJd7VwCKGsGhvhlBZZQlWqmNNDHx05h1siDVjZRZXccj3lZGX5imdauwEblt0WjFa/4Hv3b5vMkE76fz9ABYgzscnNPMTtQklif5FhWYrC1euKg/maiAB11/qWUCyCuAAG4AuBfAAAQPpP+scRn+wIAAAAABFla")!
attempt("inflate in pieces") {
    var out = Data(), ends = 0
    let filter = try OutputFilter(.decompress, using: .zlib) { if let data = $0 { out.append(data) } else { ends += 1 } }
    for at in stride(from: 0, to: deflated.count, by: 7) { try filter.write(deflated[at..<min(at + 7, deflated.count)]) }
    try filter.finalize()
    return "\(out.count) \(ends) \(String(decoding: out.prefix(12), as: UTF8.self)) \(Array(out.suffix(3)))"
}
attempt("inflate nonsense") {
    let filter = try OutputFilter(.decompress, using: .zlib) { _ in }
    try filter.write(Data(repeating: 0xFF, count: 100))
    try filter.finalize()
    return "done"
}
for (name, from, algorithm) in [("deflate", deflated, COMPRESSION_ZLIB), ("xz", packed, COMPRESSION_LZMA)] {
    var out = [UInt8](repeating: 0, count: 20000)
    let size = from.withUnsafeBytes { compression_decode_buffer(&out, 20000, $0.bindMemory(to: UInt8.self).baseAddress!, from.count, nil, algorithm) }
    show("unpack \(name)", "\(size) \(out[..<size].reduce(0) { $0 &* 31 &+ Int($1) })")
}
#endif

let plist = #"<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict><key>s</key><string>a &amp; b</string><key>i</key><integer>-5</integer><key>r</key><real>2.5</real><key>t</key><true/><key>f</key><false/><key>d</key><data>AQL/</data><key>l</key><array><string>x</string><integer>0x10</integer></array><key>w</key><date>2024-01-02T03:04:05Z</date></dict></plist>"#
let tree = try PropertyListSerialization.propertyList(from: Data(plist.utf8), options: [], format: nil)
show("plist", ordered((tree as! [String: Any]).filter { $0.key != "w" }))
show("plist's date", ((tree as! [String: Any])["w"] as? Date)?.timeIntervalSince1970)
show("write plist", String(decoding: try PropertyListSerialization.data(fromPropertyList: tree, format: .xml, options: 0), as: UTF8.self))
let binary = try PropertyListSerialization.data(fromPropertyList: ["a": 1, "b": "x", "c": Data([9]), "d": [true, 1.5]] as [String: Any], format: .binary, options: 0)
show("plist, binary and back", ordered(try PropertyListSerialization.propertyList(from: binary, options: [], format: nil)))
attempt("bad plist") { try PropertyListSerialization.propertyList(from: Data("<plist><dict>".utf8), options: [], format: nil) }
