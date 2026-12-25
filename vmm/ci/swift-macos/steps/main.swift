// steps N: does one small thing of those that uvm's programs do, to tell where a program from Linux stops.
import Darwin
import Foundation

func say(_ text: String) { print(text); fflush(stdout) }
protocol Named { var name: String { get } }
struct One: Named { var name = "one" }
final class Two: Named { var name = "two" }

let steps: [(String, () throws -> Void)] = [
    ("start", {}),
    ("numbers", { say([3, 1, 2].sorted().map { "\($0)" }.joined()) }),
    ("casts", { say(([One(), Two(), 5] as [Any]).map { ($0 as? Named)?.name ?? "-" }.joined()) }),
    ("description", { say("\(["a": 1.5]) \(Optional("x") as Any) \(Two.self)") }),
    ("text", { say(" a ".trimmingCharacters(in: .whitespaces)) }),
    ("pattern", { say("\("ab12".range(of: "[0-9]+", options: .regularExpression) != nil)") }),
    ("data", { say("\(Data("abc".utf8).base64EncodedString())") }),
    ("date", { say(ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: 0))) }),
    ("address", { say(URL(string: "https://h/a?b")!.path) }),
    ("json", { say(String(decoding: try JSONEncoder().encode(["a": [1]]), as: UTF8.self)) }),
    ("json read", { say("\(try JSONDecoder().decode([String: [Int]].self, from: Data("{\"a\":[1]}".utf8)))") }),
    ("loose json", { say("\(try JSONSerialization.jsonObject(with: Data("[1,\"a\"]".utf8)))") }),
    ("files", { say("\(FileManager.default.fileExists(atPath: "/"))") }),
    ("handle", { FileHandle.standardOutput.write(Data("written\n".utf8)) }),
    ("surroundings", { say("\(ProcessInfo.processInfo.environment.count > 0) \(NSHomeDirectory().isEmpty)") }),
    ("thread", {
        let done = DispatchSemaphore(value: 0)
        Thread.detachNewThread { done.signal() }
        done.wait()
        say("thread")
    }),
    ("task", {
        let done = DispatchSemaphore(value: 0)
        Task.detached { await withTaskGroup(of: Int.self) { g in for n in 1...3 { g.addTask { n } }; say("\(await g.reduce(0, +))") }; done.signal() }
        done.wait()
    }),
    ("program", {
        let p = Process()
        (p.executableURL, p.arguments) = (URL(fileURLWithPath: "/bin/echo"), ["program"])
        try p.run()
        p.waitUntilExit()
    }),
    ("web", { _ = URLSession(configuration: .ephemeral); say("web") }),
]

if CommandLine.arguments.count < 2 {
    for (n, step) in steps.enumerated() { print(n, step.0) }
} else {
    let step = steps[Int(CommandLine.arguments[1])!]
    try step.1()
    say("\(step.0) done")
}
